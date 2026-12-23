classdef HuntLibTest < matlab.unittest.TestCase
    % Messages, help texts, the shipped example and README blocks outside the
    % apps: what a message says to do, the defaults the continuation help
    % lists, and that the examples run as written. The tests load pckern.

    properties
        Root
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "toolbox", "examples")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (TestMethodSetup)
        function makeTemp(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods (Test)
        function aSweepFromOneStartStateSaysToRepeatIt(testCase)
            m = phasecont.Model.fromEquations("x' = a*x - b*x^3", ...
                Params = struct(a = 1, b = 1), Init = struct(x = 1));
            f = @() phasecont.ensemble(m, 1, [1 2 3; 1 1 1], [0 1], ...
                Precision = "double", Dt = 0.1, Backend = "cpu");
            testCase.verifyError(f, "phasecont:model:badParameter");
            text = messageOf(f);
            testCase.verifySubstring(text, "X0 has one column");
            testCase.verifySubstring(text, "repmat(X0(:), 1, 3)");
            testCase.verifyFalse(contains(text, "2-by-1 or 2-by-1"));
            % One parameter with its values in a column: say the shape a sweep has.
            m = phasecont.Model.fromEquations("x' = a - x", ...
                Params = struct(a = 1), Init = struct(x = 1));
            text = messageOf(@() phasecont.ensemble(m, 1, [1; 2; 3], [0 1], ...
                Precision = "double", Dt = 0.1, Backend = "cpu"));
            testCase.verifySubstring(text, "give P as 1-by-M");
            testCase.verifySubstring(text, "repmat(X0(:), 1, M)");
        end

        function aStartThatIsNotOnePointSaysHowMany(testCase)
            [m, br] = testCase.pitchfork();
            none = br.points("bp");
            f = @() phasecont.continuation(m, none, Free = "a");
            testCase.verifyError(f, "phasecont:model:badStart");
            text = messageOf(f);
            testCase.verifySubstring(text, "got 0");
            testCase.verifySubstring(text, "[BR.Specials.Label]");
            testCase.verifySubstring(text, "phasecont.equilibria");
            two = [br.points("BP"); br.points("BP")];
            text = messageOf(@() phasecont.continuation(m, two, Free = "a"));
            testCase.verifySubstring(text, "got 2 (BP, BP)");
            testCase.verifySubstring(text, "for example PTS(1)");
        end

        function freeWithoutEnoughParametersSaysSo(testCase)
            m = phasecont.Model.fromEquations("x' = -x", Init = struct(x = 1));
            f = @() phasecont.continuation(m, 0, Free = "a");
            testCase.verifyError(f, "phasecont:model:unknownParameter");
            testCase.verifySubstring(messageOf(f), "has no parameters");
            testCase.verifySubstring(messageOf(f), "Params = struct(a = 1)");
            f = @() phasecont.continuation(m, 0, Free = ["a" "b"], Type = "LP");
            testCase.verifyError(f, "phasecont:model:unknownParameter");
            testCase.verifySubstring(messageOf(f), "has no parameters");
            m = phasecont.Model.fromEquations("x' = a - x", ...
                Params = struct(a = 1), Init = struct(x = 1));
            f = @() phasecont.continuation(m, 1, Free = ["a" "b"], Type = "LP");
            testCase.verifyError(f, "phasecont:model:unknownParameter");
            testCase.verifySubstring(messageOf(f), "has 1 parameter (a)");
        end

        function freeKeepsItsIdsOnAModelWithoutParameters(testCase)
            % One name on a curve stays a bad option, as with parameters.
            m = phasecont.Model.fromEquations("x' = -x", Init = struct(x = 1));
            testCase.verifyError(@() phasecont.continuation(m, 0, Free = "a", ...
                Type = "LP"), "phasecont:model:badOption");
        end

        function aBoxErrorCountsOneVariableAsOne(testCase)
            m = phasecont.Model.fromEquations("x' = -x", Init = struct(x = 1));
            text = messageOf(@() phasecont.equilibria(m, Window = [-3 3 -1 1]));
            testCase.verifySubstring(text, "the model has 1 variable.");
            text = messageOf(@() phasecont.equilibria(m, Window = [-1 1], At = [0; 2]));
            testCase.verifySubstring(text, "with 1 entry, one per variable.");
        end

        function theContinuationHelpGivesTheDefaults(testCase)
            text = helpText("phasecont.continuation");
            for part = ["H0 = 0.01" "Hmin = 1e-8" "Hmax = 0.1" "MaxSteps = 1000" ...
                    "TolX = 1e-10" "TolF = 1e-10" "MaxNewton = 6" "MeshAdapt = 3"]
                testCase.verifySubstring(text, part);
            end
            m = phasecont.Model.fromEquations("x' = a - x", ...
                Params = struct(a = 0), Init = struct(x = 0));
            br = phasecont.continuation(m, 0, Free = "a");
            testCase.verifyEqual(numel(br.Alpha), 1001);
            testCase.verifyEqual(br.Stop, "MaxSteps");
            testCase.verifyEmpty(br.Warnings);
        end

        function directionPicksTheHalfOfASwitchedBranch(testCase)
            % The rule the continuation help states for Switch.
            testCase.verifySubstring(helpText("phasecont.continuation"), ...
                "Direction picks");
            m = testCase.pitchfork();
            up = phasecont.continuation(m, 0, Free = "a", Params = struct(a = -1), ...
                Direction = 1, Bounds = [-2 2], Switch = "BP1");
            down = phasecont.continuation(m, 0, Free = "a", Params = struct(a = 1), ...
                Direction = -1, Bounds = [-2 2], Switch = "BP1");
            testCase.verifyGreaterThan(max(up(2).U), 1);
            testCase.verifyGreaterThan(min(up(2).U), -1e-6);
            testCase.verifyLessThan(min(down(2).U), -1);
            testCase.verifyLessThan(max(down(2).U), 1e-6);
        end

        function theBatchHelpExampleRuns(testCase)
            text = helpText("phasecont.continuationBatch");
            code = extractBetween(text, "Example:", "See also");
            testCase.assertNumElements(code, 1);
            names = runBlock(char(code), ["brs" "m"]);
            testCase.verifySize(names.brs, [1 2]);
            testCase.verifyGreaterThan(numel(names.brs{1}.Alpha), 1);
            testCase.verifyGreaterThan(numel(names.brs{2}.Alpha), 1);
        end

        function theMorrisLecarExampleGivesNoWarning(testCase)
            file = fullfile(testCase.Temp, "ml.pcsession.json");
            before = warning("query", "phasecont:simulate:ignoredOption");
            testCase.verifyWarningFree( ...
                @() runExample(file));
            after = warning("query", "phasecont:simulate:ignoredOption");
            testCase.verifyEqual(after.state, before.state);
        end

        function theReadmeBlocksRunAsWritten(testCase)
            % The blocks that did not run as written, with the files the
            % README tells the reader to save. "auto" is taken as "cpu" so
            % that the test does not depend on a GPU.
            readme = readlines(fullfile(testCase.Root, "README.md"), Encoding = "UTF-8");
            back = cd(testCase.Temp);
            testCase.addTeardown(@() cd(back));
            for name = ["pendulum.m" "decay.xml"]
                at = find(contains(readme, "`" + name + "`") ...
                    & contains(lower(readme), "save this"), 1);
                testCase.assertNotEmpty(at, "README does not give " + name);
                writelines(fencedAfter(readme, at), name);
            end

            block = blockWith(readme, "Window = struct(""x""");
            names = runBlock(block, "pts");
            testCase.verifyNotEmpty(names.pts);

            names = runBlock(blockWith(readme, "fromFile(""pendulum.m"""), "m");
            testCase.verifyEqual(names.m.Parameters, "k");
            names = runBlock(blockWith(readme, "fromFile(""decay.xml"")"), "m");
            testCase.verifyEqual(names.m.Variables, "A");

            block = replace(blockWith(readme, "f64 = r.refine(3)"), """auto""", """cpu""");
            names = runBlock(block, "f64");
            testCase.verifyNotEmpty(names.f64);
        end
    end

    methods
        function [m, br] = pitchfork(testCase)
            m = phasecont.Model.fromEquations("x' = a*x - x^3", ...
                Params = struct(a = -1), Init = struct(x = 0));
            testCase.addTeardown(@() delete(m));
            if nargout > 1
                br = phasecont.continuation(m, 0, Free = "a", Bounds = [-2 2]);
            end
        end
    end
end

function runExample(file) %#ok<INUSD>
evalc("morris_lecar_session_example(File = file);");
end

function text = messageOf(f)
text = "no error";
try
    f();
catch err
    text = string(err.message);
end
end

function text = helpText(name)
text = string(evalc("help(name)"));
% Bold and link markup of the command window.
text = regexprep(text, "</?(strong|a)[^>]*>", "");
end

function block = fencedAfter(lines, at)
% The first fenced block after line AT, without its indent.
first = at + find(startsWith(strip(lines(at+1:end)), "```"), 1);
last = first + find(startsWith(strip(lines(first+1:end)), "```"), 1);
indent = strlength(lines(first)) - strlength(strip(lines(first), "left"));
block = lines(first+1:last-1);
for k = 1:numel(block)
    block(k) = extractAfter(block(k), min(indent, strlength(block(k))));
end
end

function block = blockWith(lines, marker)
% The fenced MATLAB block that holds MARKER, as one char vector.
starts = find(strip(lines) == "```matlab");
for at = starts.'
    block = fencedAfter(lines, at - 1);
    if any(contains(block, marker))
        block = char(join(block, newline));
        return
    end
end
error("HuntLibTest:noBlock", "No README block holds %s.", marker);
end

function out_ = runBlock(code_, wanted_)
% Runs CODE_ in this workspace and returns the named variables.
evalc("eval(code_)");
out_ = struct();
for name_ = wanted_
    out_.(name_) = eval(name_);
end
end
