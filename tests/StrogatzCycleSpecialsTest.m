classdef StrogatzCycleSpecialsTest < matlab.unittest.TestCase
    % The cycles of figure 8.4.3 (books/strogatz/figures/fig_8_4_3.m): their
    % special points, warnings and multipliers.
    %
    % The model is planar. The cycles start at the Hopf point mu = -1 and end
    % at a homoclinic orbit to the saddle at the origin, where the trace of
    % the Jacobian is mu < 0, so they attract up to the end. A planar branch
    % of stable cycles has no fold of cycles, no period doubling and no torus
    % point, and its multiplier beside the trivial one lies inside the unit
    % circle.

    properties (Constant)
        % A part of each warning that the branch may give. Both say that the
        % monodromy matrix loses digits near the homoclinic orbit: at some
        % points the engine then takes the multipliers from the trace of the
        % Jacobian (SPEC section 7), at others the trivial multiplier is off
        % by more than 1e-6 and by less than the limit of 0.1.
        Allowed = [
            "the monodromy matrix cannot give the Floquet multipliers"
            "points have no trivial Floquet multiplier within 1e-6 of 1"]
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            for folder = ["tests" "toolbox" fullfile("books", "strogatz", "figures")]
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
        function theCyclesOfFigure843AreStable(testCase)
            out = fig_8_4_3(Plot = false);
            testCase.addTeardown(@() delete(out.Model));
            lc = out.Cycles;
            % The branch gets close to the homoclinic orbit, where the
            % multipliers are hard to compute.
            testCase.assertGreaterThan(lc.Period(end), out.Values.periodT);

            labels = string({lc.Specials.Label});
            testCase.verifyEmpty(intersect(labels, ["LPC" "PD" "NS" "BPC"]), ...
                "special points that a planar branch of stable cycles does not have");
            for text = string(lc.Warnings(:)).'
                testCase.verifyTrue(any(contains(text, testCase.Allowed)), ...
                    "a warning that is not expected: " + text);
            end
            testCase.verifyTrue(all(lc.Stable), "unstable points");
            % The multipliers come sorted by distance from 1.
            testCase.verifyLessThanOrEqual(max(abs(lc.Eigenvalues(:, 1) - 1)), 0.1);
            testCase.verifyLessThanOrEqual(max(abs(lc.Eigenvalues(:, 2))), 1);
        end
    end
end
