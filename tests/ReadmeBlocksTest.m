classdef ReadmeBlocksTest < matlab.unittest.TestCase
    % Runs every MATLAB block of README.md, read from the file, in the order
    % of the file and in one workspace, as a reader would run them. The
    % files that the README says to save are written from the block that
    % follows each such sentence. A block fails the test when it raises an
    % error. Values are not checked here.
    %
    % Skipped names the blocks that are not run, and Changed the parts of a
    % block that are run differently: windows stay hidden, no GPU is asked
    % for and a LaTeX run has a time limit. Each entry of the two lists must
    % still be in the README.

    properties (Constant)
        % [text in the block, why it is not run]
        Skipped = [
            "xattr -dr"  "a shell command of macOS"
            "buildtool " "builds the engine in a source checkout"]
        % [text in a block, text that is run instead]
        Changed = [
            "phasecont.app.Studio;"      "phasecont.app.Studio(Visible = ""off"");"
            "phasecont.app.Studio(Model = m)" "phasecont.app.Studio(Model = m, Visible = ""off"")"
            "phasecont.app.ModelEditor;" "phasecont.app.ModelEditor(Visible = ""off"");"
            "phasecont.app.LatexStudio;" "phasecont.app.LatexStudio(Visible = ""off"");"
            "fig.Visible = ""on"";"      ""
            "Open = true"                "Open = false"
            "Backend=""auto"""           "Backend=""cpu"""
            "Backend=""opencl"""         "Backend=""cpu"""
            "Files = r.Files)"           "Files = r.Files, Timeout = 60)"]
    end

    properties
        % The app objects that the blocks made.
        Apps = {}
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            for folder = ["tests" "toolbox" fullfile("toolbox", "examples")]
                testCase.applyFixture( ...
                    matlab.unittest.fixtures.PathFixture(fullfile(root, folder)));
            end
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function everyMatlabBlockRuns(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            readme = readlines(fullfile(root, "README.md"), Encoding = "UTF-8");
            [code, language, first] = fencedBlocks(readme);
            temp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(temp.Folder));
            isFile = false(size(code));
            for at = find(contains(readme, "save this as `", IgnoreCase = true)).'
                name = regexp(readme(at), "(?i)save this as `([^`]+)`", "tokens", "once");
                next = find(first > at, 1);
                testCase.assertNotEmpty(next, "no block after README line " + at);
                writelines(code(next), name(1));
                isFile(next) = true;
            end
            testCase.assertTrue(any(isFile), "README names no file to save");

            old = get(groot, "DefaultFigureVisible");
            testCase.addTeardown(@() set(groot, "DefaultFigureVisible", old));
            set(groot, "DefaultFigureVisible", "off");
            before = findall(groot, "Type", "figure");
            testCase.addTeardown(@() delete(setdiff(findall(groot, "Type", "figure"), before)));

            matlabBlocks = find(language == "matlab" & ~isFile).';
            testCase.assertNotEmpty(matlabBlocks, "README has no MATLAB block");
            for entry = [testCase.Skipped(:, 1); testCase.Changed(:, 1)].'
                testCase.verifyTrue(any(contains(code(matlabBlocks), entry)), ...
                    "no MATLAB block of the README holds: " + entry);
            end
            names = struct();
            testCase.addTeardown(@() testCase.closeApps());
            for k = matlabBlocks
                if any(contains(code(k), testCase.Skipped(:, 1)))
                    continue
                end
                text = code(k);
                for row = 1:size(testCase.Changed, 1)
                    text = replace(text, testCase.Changed(row, 1), testCase.Changed(row, 2));
                end
                try
                    names = runBlock(text, names);
                catch err
                    % README: without latexmk, build raises this. It is the
                    % last line of its block.
                    if err.identifier ~= "phasecont:latex:engineNotFound"
                        testCase.verifyFail(sprintf("README.md line %d: %s: %s", ...
                            first(k), err.identifier, err.message));
                    end
                end
                for value = struct2cell(names).'
                    if isobject(value{1}) && startsWith(class(value{1}), "phasecont.app.")
                        testCase.Apps{end + 1} = value{1};
                    end
                end
            end
        end
    end

    methods
        function closeApps(testCase)
            for k = 1:numel(testCase.Apps)
                delete(testCase.Apps{k});
            end
            testCase.Apps = {};
        end
    end
end

function [code, language, first] = fencedBlocks(lines)
% The fenced blocks of a Markdown file: the text of each without the
% indentation of its fence, its language and the line of its first fence.
fence = find(startsWith(strip(lines, "left"), "```"));
open = fence(1:2:end);
closed = fence(2:2:end);
assert(numel(open) == numel(closed), "README.md has an unclosed code block");
code = strings(numel(open), 1);
language = strings(numel(open), 1);
for k = 1:numel(open)
    head = lines(open(k));
    indent = strlength(head) - strlength(strip(head, "left"));
    body = lines(open(k) + 1 : closed(k) - 1);
    body = regexprep(body, "^ {0," + indent + "}", "");
    code(k) = strjoin(body, newline);
    language(k) = extractAfter(strtrim(head), 3);
end
first = open;
end

function pcNames = runBlock(pcCode, pcNames)
% Runs PCCODE with the variables in the fields of PCNAMES and returns the
% variables that exist afterwards. eval runs the repository's own README.md,
% which is the point of this test.
pcList = fieldnames(pcNames);
for pcK = 1:numel(pcList)
    eval(pcList{pcK} + " = pcNames.(pcList{pcK});");
end
evalc(pcCode);
pcList = who();
for pcK = 1:numel(pcList)
    if ~startsWith(pcList{pcK}, "pc")
        pcNames.(pcList{pcK}) = eval(pcList{pcK});
    end
end
end
