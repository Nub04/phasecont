classdef StudioM6dTest < matlab.unittest.TestCase
    % Tests of the second fix of the M6 verification: openModel (and so the
    % editor's Check) is refused with phasecont:app:busy while a job goes,
    % and the status line says when an axes swap leaves end states outside
    % the window of the plane. The windows are hidden and every ensemble
    % runs on the CPU.

    properties (Constant)
        Slow = "par d=0.001" + newline + "x'=y" + newline + "y'=-sin(x)-d*y" + newline + ...
            "init x=1,y=0" + newline + "@ xlo=-2, xhi=2, ylo=-2, yhi=2" + newline + "done" + newline
        Wide = "par a=1, b=2" + newline + "x'=-a*x" + newline + "y'=-b*y" + newline + ...
            "init x=1,y=1" + newline + "@ xlo=-4, xhi=4, ylo=0, yhi=1" + newline + "done" + newline
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (Test)
        function openModelIsRefusedWhileAnEnsembleGoes(testCase)
            m = phasecont.Model.fromSource(testCase.Slow);
            testCase.addTeardown(@() delete(m));
            m2 = phasecont.Model.fromSource(testCase.Slow);
            testCase.addTeardown(@() delete(m2));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            e = st.Ensembler;
            e.setGrid(40);
            e.setT(2e4);
            e.setPrecision("double");
            e.setDt(1e-4);
            e.setBackend("cpu");
            e.setMore("MaxSteps = 1e9");
            e.start();
            testCase.addTeardown(@() cancelIfValid(e));
            testCase.verifyTrue(st.Busy);
            plane = st.Plane;
            testCase.verifyError(@() st.openModel(m2), "phasecont:app:busy");
            testCase.verifyTrue(st.Busy);
            testCase.verifySameHandle(st.Ensembler, e);
            testCase.verifySameHandle(st.Plane, plane);
            e.cancel();
            testCase.assertTrue(e.waitRun(60));
            testCase.verifyFalse(st.Busy);
            st.openModel(m2);
            testCase.verifyNotSameHandle(st.Plane, plane);
        end

        function theStatusSaysWhenASwapLeavesEndStatesOutsideTheWindow(testCase)
            m = phasecont.Model.fromSource(testCase.Wide);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            e = st.Ensembler;
            e.setGrid(5);
            e.setT(1e-3);
            e.setDt(1e-4);
            e.setPrecision("double");
            e.setBackend("cpu");
            e.start();
            testCase.assertTrue(e.waitRun(60));
            st.Plane.setAxes("y", "x");
            testCase.verifySubstring(st.Status, "The ensemble marks follow the new axes.");
            testCase.verifySubstring(st.Status, "end states lie outside the window.");
            st.Plane.setAxes("x", "y");
            testCase.verifyEqual(contains(st.Status, "outside the window"), false);
        end
    end
end

function cancelIfValid(e)
% The panel is deleted when a new model replaces the old one.
if isvalid(e)
    e.cancel();
end
end
