classdef GatewayShadowTest < matlab.unittest.TestCase
    % The toolbox calls the engine through phasecont.internal.gateway, whose
    % per-platform caller finds pckern in a private folder of the installed
    % package. A pckern file in the current folder must not run in its place.
    %
    % A repo checkout has no private folder: the caller then finds the MEX file
    % on the path, so these tests cannot show the shadow protection of the
    % installed layout. scripts/cleanInstallCheck.m does that, in the example
    % step, against the installed package.

    properties
        Root
    end

    methods (TestClassSetup)
        function findRoot(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
        end
    end

    methods (Test)
        function onlyTheCallersNameTheEngineByItsBareName(testCase)
            % Fails on 42d9577b: 17 toolbox files call pckern( by bare name.
            files = dir(fullfile(testCase.Root, "toolbox", "**", "*.m"));
            callers = "+gw" + ["win64" "glnxa64" "maca64" "maci64"];
            bare = strings(1, 0);
            for f = files(:)'
                path = fullfile(f.folder, f.name);
                if any(contains(path, filesep + callers + filesep))
                    continue
                end
                lines = readlines(path);
                code = lines(~startsWith(strtrim(lines), "%"));
                if any(~cellfun(@isempty, regexp(cellstr(code), '(?<![\w.])pckern\s*\(', "once")))
                    bare(end + 1) = string(path); %#ok<AGROW>
                end
            end
            testCase.verifyEmpty(bare, "bare pckern( call in: " + strjoin(bare, ", "));
        end

        function everyPlatformHasTheSameCaller(testCase)
            % Fails on 42d9577b: no caller files exist.
            folder = fullfile(testCase.Root, "toolbox", "+phasecont", "+internal");
            text = strings(1, 0);
            for p = ["win64" "glnxa64" "maca64" "maci64"]
                file = fullfile(folder, "+gw" + p, "call.m");
                testCase.verifyTrue(isfile(file), file);
                text(end + 1) = string(fileread(file)); %#ok<AGROW>
                testCase.verifyTrue(contains(text(end), ...
                    "[varargout{1:nargout}] = pckern(varargin{:});"), p);
            end
            testCase.verifyNumElements(unique(text), 1, ...
                "the four callers differ");
        end

        function theDispatcherNamesEveryPlatform(testCase)
            % Fails on 42d9577b: gateway.m does not exist.
            text = string(fileread(fullfile(testCase.Root, "toolbox", ...
                "+phasecont", "+internal", "gateway.m")));
            for p = ["win64" "glnxa64" "maca64" "maci64"]
                testCase.verifyTrue(contains(text, "@phasecont.internal.gw" + p + ".call;"), p);
            end
        end

        function aPrivateFunctionBeatsAFileInTheCurrentFolder(testCase)
            % Checks the MATLAB rule the layout relies on: a function in the
            % private folder of a package outranks a function of the same name
            % in the current folder, which is searched before the path. It
            % covers M-file private functions only; a MEX file in a private
            % folder is checked by scripts/cleanInstallCheck.m on the package.
            tmp = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            lib = fullfile(tmp.Folder, "lib");
            cwd = fullfile(tmp.Folder, "cwd");
            mkdir(fullfile(lib, "+shadowprobe", "private"));
            mkdir(cwd);
            writelines(["function r = call()"; "r = pckernprobe();"; "end"], ...
                fullfile(lib, "+shadowprobe", "call.m"));
            writelines(["function r = pckernprobe()"; "r = ""private"";"; "end"], ...
                fullfile(lib, "+shadowprobe", "private", "pckernprobe.m"));
            writelines(["function r = pckernprobe()"; "r = ""planted"";"; "end"], ...
                fullfile(cwd, "pckernprobe.m"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(lib));
            testCase.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(cwd));
            testCase.verifyEqual(string(shadowprobe.call()), "private");
        end

        function theGatewayPassesOutputsAndErrorsThrough(testCase)
            % Skipped when pckern has not been built, as GatewayTest does.
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            [v, lib] = phasecont.internal.gateway("version");
            [v0, lib0] = pckern("version");
            testCase.verifyEqual(v, v0);
            testCase.verifyEqual(lib, lib0);
            testCase.verifyError(@() phasecont.internal.gateway(), ...
                "phasecont:engine:badArg");
            testCase.verifyTrue(phasecont.internal.hasGateway());
        end
    end
end
