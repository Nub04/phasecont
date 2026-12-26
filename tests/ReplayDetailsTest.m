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
                testCase.verifySubstring(c.Notes, "(H): " + key + " differs");
            end
            c = cs(json, strrep(json, """coefficients"":{}", ...
                """coefficients"":{""x1"":1.5}"));
            testCase.verifySubstring(c.Notes, "(H): x1");
            c = cs(json, strrep(json, """refined"":true", """refined"":false"));
            testCase.verifySubstring(c.Notes, "(H): refined");
            c = cs(json, strrep(json, """coefficient2"":null", """coefficient2"":1.5"));
            testCase.verifySubstring(c.Notes, "(H): coefficient2");
            % A list of the wrong form in a changed file is a difference,
            % not a run that cannot be rerun.
            c = cs(json, strrep(json, """warnings"":[]", """warnings"":{""a"":1}"));
            testCase.verifySubstring(c.Notes, "warnings differ");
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

        function aCancelledRunPassesOnThePointsItStored(testCase)
            [S, header, model] = testCase.hopfSession();
            n = size(S.Records{1}.Points{1}, 2);
            at = testCase.hopfIndex(S.Records{1}.Json);
            % Before the Hopf point, just after it and all points.
            for k = [at - 1, at + 2, n]
                file = testCase.cancelled(S, header, model, k, @(rows) rows);
                r = testCase.verifyWarning(@() phasecont.session.replay(file), ...
                    "phasecont:session:cancelledRun");
                testCase.verifyTrue(r.Pass && r.Identical, "at " + k);
                testCase.verifyTrue(r.LabelsMatch && r.StopMatch);
                testCase.verifyEqual(r.Rows.Stored, k);
                testCase.verifyEqual(r.Rows.New, k);
            end
        end

        function aCancelMayCutTheLastStepShort(testCase)
            [S, header, model] = testCase.hopfSession();
            file = testCase.cancelled(S, header, model, 6, @(rows) bumped(rows, 6));
            [r, msg] = testCase.replayWithMessage(file);
            testCase.verifyTrue(r.Pass);
            testCase.verifyFalse(r.Identical);
            testCase.verifySubstring(msg, "5 stored points compared");
            % A point before the last one still counts.
            file = testCase.cancelled(S, header, model, 6, @(rows) bumped(rows, 5));
            r = testCase.replayWithMessage(file);
            testCase.verifyFalse(r.Pass);
        end

        function aCancelledRunWithNothingStoredDoesNotPass(testCase)
            [S, header, model] = testCase.hopfSession();
            file = testCase.cancelled(S, header, model, 0, @(rows) rows);
            [r, msg] = testCase.replayWithMessage(file);
            testCase.verifyFalse(r.Pass);
            testCase.verifySubstring(msg, "0 stored points");
            testCase.verifyFalse(r.Identical);
        end

        function studioSaysThatNothingWasStored(testCase)
            % "its numbers differ by 0" names the wrong reason.
            [S, header, model] = testCase.hopfSession();
            file = testCase.cancelled(S, header, model, 0, @(rows) rows);
            m = phasecont.Model.fromSource(testCase.Hopf);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
            testCase.applyFixture(matlab.unittest.fixtures.SuppressedWarningsFixture( ...
                "phasecont:session:cancelledRun"));
            st.replaySession(file);
            testCase.verifySubstring(st.Status, ...
                "Failed: run 1 (EP), it stored no points to compare.");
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


        function [r, msg] = replayWithMessage(~, file)
            lastwarn("");
            r = phasecont.session.replay(file);
            msg = string(lastwarn);
        end

        function at = hopfIndex(~, json)
            st = jsondecode(json);
            at = st.branches(1).specials(1).index;
        end

        function file = cancelled(testCase, S, header, model, n, edit)
            % The session as if its run had been cancelled after N points.
            rec = S.Records{1};
            json = regexprep(rec.Json, '"state":"[a-z]+"', '"state":"cancelled"', "once");
            json = regexprep(json, '"stop":"[A-Za-z]+"', '"stop":"Cancelled"', "once");
            json = regexprep(json, '"points":\d+', '"points":' + string(n), "once");
            points = {edit(rec.Points{1}(:, 1:n))};
            specials = rec.Specials;
            if testCase.hopfIndex(rec.Json) >= n
                specials = {zeros(size(specials{1}, 1), 0)};
                json = regexprep(json, '"specials":\[[^\[\]]*\]', '"specials":[]');
            end
            f = struct("Kind", rec.Kind, "Problem", rec.Problem, ...
                "U0", rec.U0, "P", rec.P, "ModelSha", rec.ModelSha, ...
                "Type", rec.Type, "Free", rec.Free, "Grid", rec.Grid, ...
                "N", rec.N, "Json", json, "Points", {points}, ...
                "Specials", {specials}, "Stride", rec.Stride);
            S.Records{1} = phasecont.internal.RunRecord(f);
            file = fullfile(testCase.Dir, "cancelled" + n + ".pcsession.json");
            phasecont.internal.sessionCodec.writeFile(file, header, model, ...
                S.Records, S.Items);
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

function rows = bumped(rows, k)
rows(2, k) = rows(2, k) + 0.5;
end
