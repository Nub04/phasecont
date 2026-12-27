classdef EaseMapNTest < matlab.unittest.TestCase
    % Tests N = 100, which the window of phasecont.app.Studio fills in for a
    % map that sets no @ total (docs/SPEC.md, section 8ao). A script keeps
    % the empty N. The windows are hidden.

    properties (Constant)
        Logistic = "par r=3.2" + newline + "x(t+1)=r*x*(1-x)" + newline ...
            + "init x=0.2" + newline + "done" + newline
    end

    properties
        Temp
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Temp = string(t.Folder);
        end
    end

    methods
        function st = window(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
        end

        function file = write(testCase, text)
            file = fullfile(testCase.Temp, "map.ode");
            fid = fopen(file, "w");
            fprintf(fid, "%s", text);
            fclose(fid);
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function verifyFilled(testCase, st)
            testCase.verifyEmpty(st.Plane.T);
            testCase.verifyEqual(st.Plane.runTime(), 100);
            testCase.verifyEqual(testCase.one(st, "pc-t-field").Value, '100');
            testCase.verifyEqual(testCase.one(st, "pc-t-start").Value, '100');
            testCase.verifyEqual(string(testCase.one(st, "pc-t-default").Visible), "on");
            testCase.verifySubstring(string(testCase.one(st, "pc-t-field").Tooltip), "N = 100 is the default");
        end
    end

    methods (Test)
        function aMapOpenedByTheEditorHasN100(testCase)
            st = testCase.window();
            st.Editor.openFile(testCase.write(testCase.Logistic));
            testCase.verifyFilled(st);
            testCase.verifyEqual(st.Plane.Items{1}.T(end), 100);
        end

        function aMapOpenedByTheOpenButtonHasN100(testCase)
            st = testCase.window();
            testCase.verifyTrue(st.openAsked(testCase.write(testCase.Logistic)));
            testCase.verifyFilled(st);
        end

        function aSessionOfAScriptOpenedByTheOpenButtonHasN100(testCase)
            st = testCase.window();
            st.openModel(phasecont.Model.fromSource(testCase.Logistic));
            testCase.verifyEmpty(st.Plane.runTime());
            file = fullfile(testCase.Temp, "map.json");
            st.saveSession(file);
            other = testCase.window();
            testCase.verifyTrue(other.openAsked(file));
            testCase.verifyFilled(other);
        end

        function scriptsKeepTheEmptyN(testCase)
            st = testCase.window();
            st.openModel(phasecont.Model.fromSource(testCase.Logistic));
            testCase.verifyEmpty(st.Plane.runTime());
            testCase.verifyError(@() st.Plane.runInitial(), "phasecont:app:missingTime");
        end

        function aClearedBoxGoesBackTo100AndATypedNStays(testCase)
            st = testCase.window();
            st.Editor.openFile(testCase.write(testCase.Logistic));
            st.Plane.setT(30);
            testCase.verifyEqual(st.Plane.runTime(), 30);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-default").Visible), "off");
            st.Plane.setT([]);
            testCase.verifyEqual(st.Plane.runTime(), 100);
        end

        function anEditKeepsTheNAndTheSessionDoesNotStoreIt(testCase)
            st = testCase.window();
            st.Editor.openFile(testCase.write(testCase.Logistic));
            st.Editor.setSource(replace(testCase.Logistic, "x*(1-x)", "x*(1-x)+0"));
            testCase.assertTrue(st.Editor.check(), st.Status);
            testCase.verifyFilled(st);
            file = fullfile(testCase.Temp, "s.json");
            st.saveSession(file);
            saved = jsondecode(fileread(file));
            testCase.verifyFalse(isfield(saved, "app") && isfield(saved.app, "T"));
        end

        function theDefaultNCanBeSlidHalvedAndDoubled(testCase)
            st = testCase.window();
            st.Editor.openFile(testCase.write(testCase.Logistic));
            b = testCase.one(st, "pc-slider-add");
            b.ButtonPushedFcn(b, struct());
            d = testCase.one(st, "pc-slider-target-2");
            d.Value = 't';
            d.ValueChangedFcn(d, struct());
            testCase.verifyEqual(testCase.one(st, "pc-slider-value-2").Value, 100);
            testCase.verifyEqual(testCase.one(st, "pc-slider-2").Limits, [1 200]);
            b = testCase.one(st, "pc-t-start-double");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(st.Plane.T, 200);
            testCase.verifyEqual(testCase.one(st, "pc-t-start").Value, '200');
            testCase.verifyEqual(string(testCase.one(st, "pc-t-default").Visible), "off");
            b = testCase.one(st, "pc-t-start-half");
            b.ButtonPushedFcn(b, struct());
            testCase.verifyEqual(st.Plane.T, 100);
        end

        function theEnsembleBoxShowsTheSameN(testCase)
            st = testCase.window();
            st.Editor.openFile(testCase.write(testCase.Logistic));
            st.show("Ensemble");
            box = findobj(st.Panels.Ensemble, "Tag", "pc-ens-t");
            testCase.assertNumElements(box, 1);
            testCase.verifyEqual(string(box.Value), "100");
        end
    end
end
