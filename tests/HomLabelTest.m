classdef HomLabelTest < matlab.unittest.TestCase
    % Runs curves of homoclinic orbits through phasecont.continuation and
    % checks where the special points of SPEC section 8b lie: BLU, NSF, NDS,
    % NDU, TLU, ZES, ZEU, OFU and IFU, and TLS, BLS and OFS beside them.
    %
    % Every model is the plane loop of Sandstede's model (J. Dyn. Diff. Eq.
    % 9 (1997) 269-288, SPEC section 8b), x = 1 - w^2, y = -w (1 - w^2)
    % with w' = (1 - w^2)(b - a w)/2, which is exact at mut = 0, with more
    % variables that leave the loop in place. The saddle at the origin has
    % the eigenvalues a + b, a - b and those of the added variables, so the
    % expected parameter values follow from the eigenvalues and the table of
    % tests in SPEC section 8b. Reversing time (the right-hand side negated,
    % the orbit read backwards) swaps the stable and the unstable side and
    % so turns every S label into its U label at the same parameters.

    properties
        Dir
        Names
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
        end
    end

    methods
        function hom = homCurve(testCase, spec, reversed, free, T, ntst, varargin)
            % The HOM curve of SPEC (the parameters P with the values at the
            % start, the variables Z after x and y with right-hand sides DZ,
            % and terms PLANE added to x' and y') in the parameters FREE from
            % the loop over [-T/2, T/2].
            p = spec.p;
            dx = "a*x+b*y-a*x^2+mut*x*(2-3*x)" + spec.plane(1);
            dy = "b*x+a*y-1.5*b*x^2-1.5*a*x*y-2*y*mut" + spec.plane(2);
            names = ["x" "y" spec.z];
            rhs = [dx dy spec.dz];
            if reversed
                rhs = "-(" + rhs + ")";
            end
            par = string(fieldnames(p));
            value = cellfun(@(v) sprintf("%.17g", v), struct2cell(p));
            text = "par " + join(par + "=" + string(value), ",") + newline ...
                + join(names + "'=" + rhs, newline) + newline + "init " ...
                + join(names + "=0", ",") + newline + "done" + newline;
            file = fullfile(testCase.Dir, "m" + string(randi(1e9)) + ".ode");
            writelines(text, file);
            m = phasecont.Model(file, Evaluator = "jit");
            testCase.Names = m.Parameters;
            testCase.addTeardown(@() delete(m));

            f = @(~, w) (1 - w.^2) .* (p.b - p.a*w) / 2;
            o = odeset(RelTol = 1e-12, AbsTol = 1e-14);
            ts = linspace(0, T/2, 2001).';
            [~, later] = ode45(f, ts, 0, o);
            [~, earlier] = ode45(f, -ts, 0, o);
            w = [flipud(earlier(2:end)); later];
            x = [1 - w.^2, -w.*(1 - w.^2), zeros(numel(w), numel(spec.z))];
            if reversed
                x = flipud(x);
            end
            start = struct(t = [-flipud(ts(2:end)); ts], x = x, p = p);
            hom = phasecont.continuation(m, start, "Type", "HOM", "Free", free, ...
                "NTST", ntst, "NCOL", 4, "MaxNewton", 15, varargin{:});
        end

        function text = specialsText(testCase, hom, parameter)
            text = "none";
            if ~isempty(hom.Specials)
                p = testCase.Names == parameter;
                text = join(arrayfun(@(s) string(s.Label) + "@" + ...
                    sprintf("%.8g", s.P(p)), hom.Specials(:).'), " ");
            end
        end

        function verifyAt(testCase, hom, parameter, label, value, tol)
            % One special point has LABEL, and its PARAMETER is VALUE.
            at = find(string(labelsOf(hom)) == label);
            testCase.verifyNumElements(at, 1, ...
                label + " in: " + testCase.specialsText(hom, parameter));
            if isscalar(at)
                p = hom.Specials(at).P(testCase.Names == parameter);
                testCase.verifyEqual(p, value, label, AbsTol = tol);
            end
        end
    end

    methods (Test)
        function stableSaddleFocusLabels(testCase)
            % The added pair c +- i w: the eigenvalues are a - b = -1.25,
            % c +- i w and a + b = 0.75. The pair leads for c > -1.25.
            % NSF: c + (a + b) = 0. NDS: 2 c + (a + b) = 0. TLS: the pair
            % passes a - b.
            hom = testCase.homCurve(focus(-0.25), false, ["mut" "c"], 20, 60, ...
                Bounds = [-2.1 -0.2], Hmax = 0.05);
            testCase.verifyEqual(hom.Stop, "Bounds");
            testCase.verifyAt(hom, "c", "NSF", -0.75, 1e-5);
            testCase.verifyAt(hom, "c", "NDS", -0.375, 1e-5);
            testCase.verifyAt(hom, "c", "TLS", -1.25, 1e-5);
        end

        function unstableSaddleFocusLabels(testCase)
            hom = testCase.homCurve(focus(-0.25), true, ["mut" "c"], 20, 60, ...
                Bounds = [-2.1 -0.2], Hmax = 0.05);
            testCase.verifyEqual(hom.Stop, "Bounds");
            testCase.verifyAt(hom, "c", "NSF", -0.75, 1e-5);
            testCase.verifyAt(hom, "c", "NDU", -0.375, 1e-5);
            testCase.verifyAt(hom, "c", "TLU", -1.25, 1e-5);
        end

        function belyakovPointsOnBothSides(testCase)
            % The added block [c 1; -d c] has the eigenvalues c +- sqrt(-d):
            % two real ones for d < 0, a pair for d > 0 and a Jordan block at
            % d = 0.
            spec = struct("p", struct(a = -0.25, b = 1, mut = 0, c = -0.4, d = -0.04), ...
                "z", ["z1" "z2"], "dz", ["c*z1+z2" "-d*z1+c*z2"], "plane", ["" ""]);
            sides = ["BLS" "BLU"];
            for reversed = [false true]
                hom = testCase.homCurve(spec, reversed, ["mut" "d"], 20, 60, ...
                    Bounds = [-0.05 0.05], Hmax = 0.01);
                testCase.verifyEqual(hom.Stop, "Bounds");
                testCase.verifyAt(hom, "d", sides(reversed + 1), 0, 1e-5);
            end
        end

        function orbitFlipsOnBothSides(testCase)
            % SPEC section 8b, test 2: z' = c z + mu x with (a, b, c) =
            % (-0.5, 2.5, -1) has an orbit flip at mu = 0.
            spec = struct("p", struct(a = -0.5, b = 2.5, mut = 0, c = -1, mu = -0.1), ...
                "z", "z", "dz", "c*z+mu*x", "plane", ["" ""]);
            sides = ["OFS" "OFU"];
            for reversed = [false true]
                hom = testCase.homCurve(spec, reversed, ["mut" "mu"], 20, 160, ...
                    Bounds = [-0.1 0.1], Hmax = 0.05);
                testCase.verifyEqual(hom.Stop, "Bounds");
                testCase.verifyAt(hom, "mu", sides(reversed + 1), 0, 1e-8);
            end
        end

        function unstableInclinationFlip(testCase)
            % The model and the oracle value of SPEC section 8b-3 with time
            % reversed: IFU where the forward run has IFS.
            spec = struct("p", struct(a = -0.25, b = 1, mut = 0, c = -3, mu = 0, ...
                alpha = 0, beta = 1, gamma = 0), "z", "z", ...
                "dz", "c*z+mu*x+gamma*x*z+alpha*beta*(x^2*(1-x)-y^2)", ...
                "plane", ["-alpha*z*x*(2-3*x)" "+2*y*alpha*z"]);
            hom = testCase.homCurve(spec, true, ["mut" "alpha"], 20, 160, ...
                Bounds = [-0.1 2.1], Hmax = 0.05, InclinationFlips = true);
            testCase.verifyEqual(hom.Stop, "Bounds");
            testCase.verifyAt(hom, "alpha", "IFU", 1.8961, 5e-3);
        end

        function aZeroEigenvalueOfTheSaddle(testCase)
            % z' = q z: q is an eigenvalue of the saddle, the leading stable
            % one for q < 0 and the leading unstable one for q > 0. The run
            % ends there.
            sides = ["ZES" "ZEU"];
            from = [-0.5 0.5];
            direction = [1 -1];
            for k = 1:2
                spec = struct("p", struct(a = -0.25, b = 1, mut = 0, q = from(k)), ...
                    "z", "z", "dz", "q*z", "plane", ["" ""]);
                hom = testCase.homCurve(spec, false, ["mut" "q"], 20, 60, ...
                    Bounds = [-0.6 0.6], Hmax = 0.05, Direction = direction(k));
                testCase.verifyAt(hom, "q", sides(k), 0, 1e-3);
                testCase.verifyEqual(hom.Stop, "Error");
            end
        end
    end
end

function spec = focus(a)
spec = struct("p", struct(a = a, b = 1, mut = 0, c = -2, w = 0.7), ...
    "z", ["z1" "z2"], "dz", ["c*z1+w*z2" "-w*z1+c*z2"], "plane", ["" ""]);
end

function labels = labelsOf(hom)
labels = arrayfun(@(s) string(s.Label), hom.Specials);
end
