classdef ReplayDetailsTest < matlab.unittest.TestCase
    % Replay and what a stored run says besides its numbers: the
    % coefficients of the special points and the warnings.

    properties (Constant)
        Hopf = "par mu=-1" + newline + ...
            "x' = mu*x - y - x*(x^2 + y^2)" + newline + ...
            "y' = x + mu*y - y*(x^2 + y^2)" + newline + "done";
    end

    properties
        Dir
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods (Test)
        function aChangedCoefficientIsNotIdentical(testCase)
            [S, header, model] = testCase.hopfSession();
            json = S.Records{1}.Json;
            l1 = regexp(json, '"coefficient":[-0-9.eE+]+', "match", "once");
            testCase.assertNotEqual(l1, "", "the run has a Hopf point with l1");
            file = testCase.changed(S, header, model, ...
                strrep(json, l1, """coefficient"":-123"), "l1");
            r = testCase.verifyWarning(@() phasecont.session.replay(file), ...
                "phasecont:session:differs");
            testCase.verifyFalse(r.Identical);
            testCase.verifyTrue(r.Pass);
            testCase.verifyTrue(r.LabelsMatch && r.StopMatch);
        end

        function aChangedWarningIsNotIdentical(testCase)
            [S, header, model] = testCase.hopfSession();
            json = S.Records{1}.Json;
            testCase.assertTrue(contains(json, """warnings"":[]"));
            file = testCase.changed(S, header, model, ...
                strrep(json, """warnings"":[]", """warnings"":[""other""]"), "warn");
            r = testCase.verifyWarning(@() phasecont.session.replay(file), ...
                "phasecont:session:differs");
            testCase.verifyFalse(r.Identical);
            testCase.verifyTrue(r.Pass);
        end

        function theDifferenceIsNamed(testCase)
            [S, ~, ~] = testCase.hopfSession();
            json = S.Records{1}.Json;
            cs = @phasecont.internal.sessionCodec.compareStatus;
            for key = ["coefficient" "omega"]
                c = cs(json, regexprep(json, """" + key + """:[-0-9.eE+]+", ...
                    """" + key + """:-123", "once"));
                testCase.verifyFalse(c.Details);
                testCase.verifyTrue(c.Structure && c.Labels && c.Stops);
                testCase.verifySubstring(c.Notes, "(H): " + key);
            end
            c = cs(json, strrep(json, """coefficients"":{}", ...
                """coefficients"":{""x1"":1.5}"));
            testCase.verifySubstring(c.Notes, "(H): x1");
            c = cs(json, strrep(json, """refined"":true", """refined"":false"));
            testCase.verifySubstring(c.Notes, "(H): refined");
            c = cs(json, strrep(json, """coefficient2"":null", """coefficient2"":1.5"));
            testCase.verifySubstring(c.Notes, "(H): coefficient2");
        end

        function aValueTheFileDoesNotStoreIsNoDifference(testCase)
            [S, header, model] = testCase.hopfSession();
            json = S.Records{1}.Json;
            old = regexprep(json, '"(coefficient|omega)":[-0-9.eE+]+', '"$1":null');
            old = regexprep(old, ',?"warnings":\[\]', '');
            old = regexprep(old, ',?"normalization":"[^"]*"', '');
            testCase.assertNotEqual(old, json);
            file = testCase.changed(S, header, model, old, "old");
            r = testCase.verifyWarningFree(@() phasecont.session.replay(file));
            testCase.verifyTrue(r.Identical && r.Pass);
        end

    end

    methods
        function [S, header, model] = hopfSession(testCase)
            m = phasecont.Model.fromSource(testCase.Hopf);
            testCase.addTeardown(@() delete(m));
            rest = phasecont.equilibrium(m, [0 0]);
            ep = phasecont.continuation(m, rest, Free = "mu", ...
                Bounds = [-1 1], MaxSteps = 200);
            file = fullfile(testCase.Dir, "hopf.pcsession.json");
            save(phasecont.Session(m, {ep}), file);
            S = phasecont.internal.sessionCodec.readFile(file);
            header = struct("Created", "2026-11-01T00:00:00Z", ...
                "EngineName", "pckern", "EngineVersion", "x", ...
                "Platform", string(computer("arch")), "Matlab", "2026b");
            model = struct("Name", "hopf.ode", "Source", m.Source, ...
                "Sha256", m.SourceSha256, "Evaluator", m.Evaluator);
        end


        function file = changed(testCase, S, header, model, json, name)
            % The session with JSON as the stored status of its first run.
            rec = S.Records{1};
            f = struct("Kind", rec.Kind, "Problem", rec.Problem, ...
                "U0", rec.U0, "P", rec.P, "ModelSha", rec.ModelSha, ...
                "Type", rec.Type, "Free", rec.Free, "Grid", rec.Grid, ...
                "N", rec.N, "Json", json, "Points", {rec.Points}, ...
                "Specials", {rec.Specials}, "Stride", rec.Stride);
            S.Records{1} = phasecont.internal.RunRecord(f);
            file = fullfile(testCase.Dir, name + ".pcsession.json");
            phasecont.internal.sessionCodec.writeFile(file, header, model, ...
                S.Records, S.Items);
        end
    end
end

