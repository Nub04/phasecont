classdef RunObjectTest < matlab.unittest.TestCase
    % phasecont.Run with a model that is deleted while it runs, and with an
    % abbreviated Plot option.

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
        function br = afterDelete(testCase, m, start, varargin)
            r = phasecont.Run.continuation(m, start, varargin{:});
            testCase.addTeardown(@() delete(r));
            delete(m);
            br = r.result();
            testCase.verifyEqual(r.State, "done");
        end
    end

    methods (Test)
        function theResultSurvivesADeletedModel(testCase)
            src = "par a=-1" + newline + "x'=a+x^2" + newline + "done" + newline;
            want = phasecont.continuation(phasecont.Model.fromSource(src), -1, ...
                Free = "a", MaxSteps = 10);
            br = testCase.afterDelete(phasecont.Model.fromSource(src), -1, ...
                Free = "a", MaxSteps = 10);
            testCase.verifyEqual(br.Alpha, want.Alpha);
            testCase.verifyEqual(br.U, want.U);
            testCase.verifyEqual(br.Free, "a");
        end

        function aMapAndADelayRunKeepTheirLayout(testCase)
            map = "par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + "done" + newline;
            args = {0.6, "Free", "r", "MaxSteps", 40};
            want = phasecont.continuation(phasecont.Model.fromSource(map), args{:});
            br = testCase.afterDelete(phasecont.Model.fromSource(map), args{:});
            testCase.verifyEqual(br.Tests, want.Tests);
            testCase.verifyEqual(br.Stable, want.Stable);
            testCase.verifyEqual(br.Iterate, want.Iterate);
            testCase.verifyEqual([br.Specials.Label], [want.Specials.Label]);

            dde = "par r=1.3,tau=1" + newline + "x'=r*x*(1-delay(x,tau))" + newline + "done" + newline;
            args = {1, "Free", "r", "Roots", struct("N", 20, "ReMin", -0.5), ...
                "Bounds", [1.2 2], "Hmax", 0.1};
            want = phasecont.continuation(phasecont.Model.fromSource(dde), args{:});
            br = testCase.afterDelete(phasecont.Model.fromSource(dde), args{:});
            testCase.verifyEqual(br.RootCount, want.RootCount);
            testCase.verifyEqual(br.U, want.U);
            testCase.verifyEqual(br.Specials.P, want.Specials.P);
        end
        function anAbbreviatedPlotIsRefusedAsPlot(testCase)
            m = phasecont.Model.fromEquations("x' = a + x^2", Params = struct(a = -1), ...
                Init = struct(x = -1));
            testCase.addTeardown(@() delete(m));
            for name = ["Plo" "pl" "PLOT"]
                testCase.verifyError(@() phasecont.Run.continuation(m, -1, ...
                    "Free", "a", name, true), "phasecont:run:badOption", name);
            end
        end
    end
end
