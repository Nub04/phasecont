classdef AotEvictTest < matlab.unittest.TestCase
    % Tests the AOT cache eviction and the staging-folder reaper
    % (phasecont.internal.aotCacheTrim, aotCacheStamp) on fake folders and
    % files. No compiler and no pckern are needed.

    properties
        Root
    end

    methods (TestMethodSetup)
        function makeRoot(testCase)
            f = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Root = fullfile(f.Folder, "cache");
            mkdir(testCase.Root);
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, "toolbox")));
        end
    end

    methods
        function key = fakeKey(testCase, digit, bytes, stampTime)
            % A key folder of 80 hex digits and an underscore, with a
            % library of BYTES bytes and a stamp of STAMPTIME.
            key = string(repmat(char(digit), 1, 80)) + "_fakecc";
            folder = fullfile(testCase.Root, key);
            mkdir(folder);
            fid = fopen(fullfile(folder, "pcaot_" + digit + "." + mexext), "w");
            fwrite(fid, zeros(1, bytes, "uint8"));
            fclose(fid);
            if ~isnan(stampTime)
                phasecont.internal.aotCacheStamp(folder, stampTime);
            end
        end

        function name = fakeStage(testCase, name)
            mkdir(fullfile(testCase.Root, name));
            fid = fopen(fullfile(testCase.Root, name, "junk.c"), "w");
            fwrite(fid, "x");
            fclose(fid);
        end

        function verifyThere(testCase, name, expected)
            testCase.verifyEqual(isfolder(fullfile(testCase.Root, name)), expected, name);
        end
    end

    methods (Test)
        function evictsOldestFirstUntilItFits(testCase)
            % Fails on 42d9577b: nothing is deleted and the call raises.
            a = testCase.fakeKey("a", 100, 1000);
            b = testCase.fakeKey("b", 100, 3000);
            c = testCase.fakeKey("c", 100, 2000);
            % 300 used, 100 needed, cap 350: two folders must go.
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 250, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEqual(rep.Evicted, [a, c]);
            testCase.verifyThere(a, false);
            testCase.verifyThere(c, false);
            testCase.verifyThere(b, true);
        end

        function evictsNothingWhenItAlreadyFits(testCase)
            a = testCase.fakeKey("a", 100, 1000);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 500, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEmpty(rep.Evicted);
            testCase.verifyThere(a, true);
        end

        function neverEvictsKeptKeys(testCase)
            % The oldest folder is the one being admitted; the next is
            % loaded in this process. Both stay, the third goes.
            a = testCase.fakeKey("a", 100, 1000);
            b = testCase.fakeKey("b", 100, 2000);
            c = testCase.fakeKey("c", 100, 3000);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 350, 100, ...
                [a, b], @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEqual(rep.Evicted, c);
            testCase.verifyThere(a, true);
            testCase.verifyThere(b, true);
        end

        function evictsNothingWhenKeptKeysBlock(testCase)
            % No cache folder may be deleted when that cannot make room.
            a = testCase.fakeKey("a", 100, 1000);
            b = testCase.fakeKey("b", 100, 2000);
            c = testCase.fakeKey("c", 300, 3000);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 350, 100, ...
                c, @() 5000);
            testCase.verifyFalse(fits);
            testCase.verifyEmpty(rep.Evicted);
            testCase.verifyThere(a, true);
            testCase.verifyThere(b, true);
        end

        function missingStampIsOldest(testCase)
            a = testCase.fakeKey("a", 100, NaN);
            b = testCase.fakeKey("b", 100, 10);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 250, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEqual(rep.Evicted, a);
            testCase.verifyThere(b, true);
        end

        function stampOrdersByUse(testCase)
            % A hit refreshes the stamp, so the folder it names outlives a
            % newer one that was not used.
            a = testCase.fakeKey("a", 100, 1000);
            b = testCase.fakeKey("b", 100, 2000);
            phasecont.internal.aotCacheStamp(fullfile(testCase.Root, a), 3000);
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 250, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyEqual(rep.Evicted, b);
            testCase.verifyThere(a, true);
        end

        function reapsOldStagingOnly(testCase)
            % Fails on 42d9577b: staging folders are never deleted.
            old = testCase.fakeStage("tp1111");
            key = testCase.fakeKey("a", 10, 1000);
            now = posixtime(datetime("now", TimeZone = "UTC"));
            % A clock 25 hours ahead makes every folder look 25 hours old.
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 1e9, 1, ...
                strings(1, 0), @() now + 25 * 3600);
            testCase.verifyEqual(rep.Reaped, old);
            testCase.verifyThere(old, false);
            testCase.verifyThere(key, true);
        end

        function keepsFreshStaging(testCase)
            fresh = testCase.fakeStage("tp2222");
            now = posixtime(datetime("now", TimeZone = "UTC"));
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 1e9, 1, ...
                strings(1, 0), @() now + 23 * 3600);
            testCase.verifyEmpty(rep.Reaped);
            testCase.verifyThere(fresh, true);
        end

        function stagingDoesNotCountTowardCap(testCase)
            testCase.fakeStage("tp3333");
            a = testCase.fakeKey("a", 100, 1000);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 200, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEmpty(rep.Evicted);
            testCase.verifyThere(a, true);
        end

        function ignoresLockFileAndPlainFiles(testCase)
            fid = fopen(fullfile(testCase.Root, "publish.lock"), "w");
            fclose(fid);
            now = posixtime(datetime("now", TimeZone = "UTC"));
            phasecont.internal.aotCacheTrim(testCase.Root, 1e9, 1, ...
                strings(1, 0), @() now + 48 * 3600);
            testCase.verifyTrue(isfile(fullfile(testCase.Root, "publish.lock")));
        end

        function refusesLinksLeadingOutsideTheRoot(testCase)
            % Fails on 42d9577b only in that nothing is deleted there. A
            % link named like a staging folder or a key must not make the
            % sweep delete the folder it points to.
            testCase.assumeTrue(isunix, "symbolic links need Unix");
            outside = fullfile(fileparts(testCase.Root), "outside");
            mkdir(outside);
            fid = fopen(fullfile(outside, "pcaot_x." + mexext), "w");
            fwrite(fid, zeros(1, 500, "uint8"));
            fclose(fid);
            keyName = string(repmat('d', 1, 80)) + "_link";
            [s1, ~] = system("ln -s '" + outside + "' '" + fullfile(testCase.Root, "tplink") + "'");
            [s2, ~] = system("ln -s '" + outside + "' '" + fullfile(testCase.Root, keyName) + "'");
            testCase.assertEqual([s1 s2], [0 0]);
            now = posixtime(datetime("now", TimeZone = "UTC"));
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 10, 1, ...
                strings(1, 0), @() now + 48 * 3600);
            testCase.verifyTrue(isfile(fullfile(outside, "pcaot_x." + mexext)));
            testCase.verifyEmpty(rep.Reaped);
            testCase.verifyEmpty(rep.Evicted);
            testCase.verifyEqual(sort(rep.Skipped), sort(["tplink", keyName]));
        end

        function stampWritesAndIgnoresMissingFolder(testCase)
            folder = fullfile(testCase.Root, "tp4444");
            mkdir(folder);
            phasecont.internal.aotCacheStamp(folder, 1234.5);
            testCase.verifyEqual(str2double(fileread(fullfile(folder, "use.stamp"))), 1234.5);
            testCase.verifyWarningFree(@() phasecont.internal.aotCacheStamp( ...
                fullfile(testCase.Root, "gone"), 1));
        end

        function stampLeavesNoTemporaryFile(testCase)
            % Fails on 42d9577b: aotCacheStamp writes use.stamp in place,
            % and a reader could see a half-written file. Now it moves a
            % complete file over the stamp and leaves nothing else.
            folder = fullfile(testCase.Root, "tp5555");
            mkdir(folder);
            phasecont.internal.aotCacheStamp(folder, 1);
            phasecont.internal.aotCacheStamp(folder, 2);
            files = dir(folder);
            files = string({files(~[files.isdir]).name});
            testCase.verifyEqual(files, "use.stamp");
            testCase.verifyEqual(str2double(fileread(fullfile(folder, "use.stamp"))), 2);
        end

        function equalStampsEvictByName(testCase)
            % Fails on 42d9577b (no aotCacheTrim). Equal stamps break by
            % name, not by the order dir returns.
            c = testCase.fakeKey("c", 100, 1000);
            a = testCase.fakeKey("a", 100, 1000);
            b = testCase.fakeKey("b", 100, 1000);
            [fits, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 250, 100, ...
                strings(1, 0), @() 5000);
            testCase.verifyTrue(fits);
            testCase.verifyEqual(rep.Evicted, [a, b]);
            testCase.verifyThere(c, true);
        end

        function reapsOldKeyFolderWithoutLibrary(testCase)
            % Fails on 42d9577b: a key folder with no library is never
            % removed.
            now = posixtime(datetime("now", TimeZone = "UTC"));
            old = string(repmat('e', 1, 80)) + "_empty";
            other = string(repmat('f', 1, 80)) + "_empty";
            kept = string(repmat('9', 1, 80)) + "_empty";
            for n = [old other kept]
                mkdir(fullfile(testCase.Root, n));
                phasecont.internal.aotCacheStamp(fullfile(testCase.Root, n), now);
            end
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 1000, 1, ...
                kept, @() now + 25 * 3600);
            testCase.verifyEqual(sort(rep.Reaped), sort([old other]));
            testCase.verifyThere(kept, true);
            [~, rep] = phasecont.internal.aotCacheTrim(testCase.Root, 1000, 1, ...
                strings(1, 0), @() now + 60);
            testCase.verifyEmpty(rep.Reaped);
            testCase.verifyThere(kept, true);
        end

        function knownKeysKeepAllOnWindowsOnlyOneOnUnix(testCase)
            % Fails on 42d9577b: aotKnownKeys does not exist. On Unix the
            % list holds only the key being admitted and does not grow.
            testCase.addTeardown(@() clear("aotKnownKeys"));
            clear aotKnownKeys
            f = @phasecont.internal.aotKnownKeys;
            f("k1", true, true);
            f("k2", true, true);
            testCase.verifyEqual(f("k3", false, true), ["k1" "k2" "k3"]);
            clear aotKnownKeys
            f("k1", true, false);
            f("k2", true, false);
            testCase.verifyEqual(f("k3", false, false), "k3");
            testCase.verifyEqual(f("k1", false, true), "k1");
        end
    end
end
