classdef ModelRoutesTest < matlab.unittest.TestCase
    % Runs analyses on models that were built without an .ode file. Every
    % route of phasecont.Model builds the Hopf normal form below, and each
    % route then goes through equilibrium, an EP branch with its Hopf point,
    % the LC branch from that point, a CPU ensemble and a session round trip.
    % tests/ModelInputTest.m checks that the routes build the right
    % right-hand side; this class checks that the models work in the engine.
    %
    %   x' = mu*x - y - x*(x^2 + y^2)
    %   y' = x + mu*y - y*(x^2 + y^2)
    %
    % Closed forms, from r' = r*(mu - r^2) and theta' = 1 in polar form:
    %   - The origin is an equilibrium for every mu. The Jacobian there is
    %     [mu -1; 1 mu], with eigenvalues mu +- i.
    %   - So there is a Hopf point at mu = 0 with omega = 1. The model is
    %     the normal form of ContinuationTest.HopfC with c = -1, whose first
    %     Lyapunov coefficient is 2c = -2 (supercritical).
    %   - For mu > 0 the circle r = sqrt(mu) is a stable cycle with period
    %     exactly 2*pi, because theta' = 1 does not depend on r.
    %
    % Route "sbml" writes x and y as species with rate rules. SBML can
    % express this system, so no simpler model is needed. The suite needs the
    % MEX binary.

    properties (Constant)
        % The parameter value every route starts from. The Hopf point at
        % mu = 0 lies above it, so a run toward larger mu crosses it.
        Mu0 = -0.5
    end

    properties
        Dir
    end

    properties (TestParameter)
        Route = {"source", "equations", "table", "function", "mfile", "sbml"}
        Evaluator = {"jit", "fallback"}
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

    methods
        function f = write(testCase, name, text)
            f = fullfile(testCase.Dir, name);
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(text), "char");
            fclose(fid);
        end

        function m = track(testCase, m)
            testCase.addTeardown(@() delete(m));
        end

        function body = sbml(~, level3Body)
            body = "<?xml version=""1.0"" encoding=""UTF-8""?>" + ...
                "<sbml xmlns=""http://www.sbml.org/sbml/level3/version1/core"" " + ...
                "level=""3"" version=""1""><model id=""hopf"">" + level3Body + ...
                "</model></sbml>";
        end

        function text = hopfSbml(testCase)
            % x and y are species with rate rules and mu is a constant
            % parameter. No reaction is needed: a rate rule gives the state
            % its right side as written, so nothing is divided by the
            % compartment size.
            mml = "http://www.w3.org/1998/Math/MathML";
            ci = @(s) "<ci>" + s + "</ci>";
            op = @(name, a, b) "<apply><" + name + "/>" + a + b + "</apply>";
            r2 = op("plus", op("times", ci("x"), ci("x")), ...
                op("times", ci("y"), ci("y")));
            fx = op("minus", op("minus", op("times", ci("mu"), ci("x")), ...
                ci("y")), op("times", ci("x"), r2));
            fy = op("minus", op("plus", ci("x"), ...
                op("times", ci("mu"), ci("y"))), op("times", ci("y"), r2));
            rule = @(v, f) "<rateRule variable=""" + v + """><math xmlns=""" ...
                + mml + """>" + f + "</math></rateRule>";
            species = @(id, c0) "<species id=""" + id + """ compartment=""C"" " + ...
                "initialConcentration=""" + c0 + """ boundaryCondition=""true"" " + ...
                "constant=""false"" hasOnlySubstanceUnits=""false""/>";
            text = testCase.sbml( ...
                "<listOfCompartments><compartment id=""C"" size=""1"" " + ...
                "constant=""true""/></listOfCompartments>" + ...
                "<listOfSpecies>" + species("x", "0.1") + species("y", "0") + ...
                "</listOfSpecies>" + ...
                "<listOfParameters><parameter id=""mu"" value=""" + ...
                string(testCase.Mu0) + """ constant=""true""/></listOfParameters>" + ...
                "<listOfRules>" + rule("x", fx) + rule("y", fy) + "</listOfRules>");
        end

        function m = hopfModel(testCase, route, ev)
            % The Hopf normal form built through one route, with mu = Mu0.
            mu0 = testCase.Mu0;
            switch route
                case "source"
                    m = phasecont.Model.fromSource( ...
                        "par mu=" + string(mu0) + newline + ...
                        "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
                        "y'=x+mu*y-y*(x^2+y^2)" + newline + ...
                        "init x=0.1,y=0" + newline + "done" + newline, ...
                        Evaluator = ev);
                case "equations"
                    m = phasecont.Model.fromEquations( ...
                        ["x' = mu*x - y - x*(x^2 + y^2)"; ...
                        "dy/dt = x + mu*y - y*(x^2 + y^2)"], ...
                        Params = struct(mu = mu0), ...
                        Init = struct(x = 0.1, y = 0), Evaluator = ev);
                case "table"
                    states = table(["x"; "y"], ...
                        ["mu*x - y - x*(x^2 + y^2)"; ...
                        "x + mu*y - y*(x^2 + y^2)"], [0.1; 0], ...
                        VariableNames = ["Name" "Rhs" "Init"]);
                    params = table("mu", mu0, VariableNames = ["Name" "Value"]);
                    m = phasecont.Model.fromTable(States = states, ...
                        Params = params, Evaluator = ev);
                case "function"
                    h = @(t, x, p) [ ...
                        p(1)*x(1) - x(2) - x(1)*(x(1)^2 + x(2)^2); ...
                        x(1) + p(1)*x(2) - x(2)*(x(1)^2 + x(2)^2)];
                    m = phasecont.Model.fromFunction(h, Init = [0.1; 0], ...
                        Params = struct(mu = mu0), StateNames = ["x"; "y"], ...
                        Evaluator = ev);
                case "mfile"
                    f = testCase.write("hopf_rhs.m", ...
                        "function dydt = hopf_rhs(t, u, p)" + newline + ...
                        "% Hopf normal form" + newline + ...
                        "dydt = zeros(2, 1);" + newline + ...
                        "dydt(1) = p(1)*u(1) - u(2) - u(1)*(u(1)^2 + u(2)^2);" + newline + ...
                        "dydt(2) = u(1) + p(1)*u(2) - u(2)*(u(1)^2 + u(2)^2);" + newline + ...
                        "end" + newline);
                    m = phasecont.Model.fromFile(f, Init = [0.1; 0], ...
                        Params = struct(mu = mu0), StateNames = ["x"; "y"], ...
                        Evaluator = ev);
                case "sbml"
                    f = testCase.write("hopf.xml", testCase.hopfSbml());
                    m = phasecont.Model.fromFile(f, Evaluator = ev);
                otherwise
                    error("ModelRoutesTest:route", "Unknown route %s.", route);
            end
            m = testCase.track(m);
        end

        function [ep, h, lc] = diagram(testCase, m)
            % An EP branch in mu from Mu0 through the Hopf point, and the LC
            % branch from that point. The options are those of
            % ContinuationTest.test2HopfNormalFormL1Is2c and of
            % CycleTest.hopfStartGivesTheBrusselatorCycle.
            eq = phasecont.equilibrium(m, [0.05; 0.05], ...
                Params = struct(mu = testCase.Mu0), Tol = 1e-12);
            ep = phasecont.continuation(m, eq, Free = "mu", Direction = 1, ...
                MaxSteps = 60, Bounds = [-1 1], H0 = 0.01, Hmin = 1e-8, Hmax = 0.1, ...
                TolX = 1e-10, TolF = 1e-10, MaxNewton = 6);
            h = ep.points("H");
            testCase.assertSize(h, [1 1]);
            lc = phasecont.continuation(m, h, Type = "LC", Free = "mu", ...
                NTST = 20, NCOL = 4, Bounds = [-0.1 1], MaxSteps = 100, ...
                H0 = 0.01, Hmin = 1e-8, Hmax = 0.1, TolX = 1e-10, ...
                TolF = 1e-10, MaxNewton = 6, MeshAdapt = 3);
        end
    end

    methods (Test)
        function theRightHandSideIsTheHopfNormalForm(testCase, Route, Evaluator)
            % The closed form below is the model of the header, written with
            % another association of the products than any route uses. Each
            % route differs from it by a few units of roundoff, about 1e-15
            % for values near 1, so 1e-13 leaves a margin of two decades.
            m = testCase.hopfModel(Route, Evaluator);
            testCase.verifyEqual(sort(m.Variables), ["x" "y"]);
            ix = find(m.Variables == "x");
            iy = find(m.Variables == "y");
            x = 0.3;
            y = -0.7;
            mu = 0.2;
            u = zeros(2, 1);
            u([ix iy]) = [x; y];
            want = zeros(2, 1);
            want(ix) = mu*x - y - x*(x*x + y*y);
            want(iy) = x + mu*y - y*(x*x + y*y);
            testCase.verifyEqual(m.rhs(u, struct(mu = mu)), want, ...
                RelTol = 1e-13, AbsTol = 1e-13);
        end

        function equilibriumFindsTheOriginAndItsEigenvalues(testCase, Route, Evaluator)
            m = testCase.hopfModel(Route, Evaluator);
            mu = testCase.Mu0;
            pt = phasecont.equilibrium(m, [0.05; 0.05], ...
                Params = struct(mu = mu), Tol = 1e-12);
            testCase.verifyEqual(pt.Label, "EP");
            % At mu < 0 the origin is the only equilibrium (r*(mu - r^2) = 0
            % has only r = 0). Newton is asked for 1e-12 on step and
            % residual, and the Jacobian is near the identity rotation, so
            % the position is within 1e-10.
            testCase.verifyEqual(pt.U, [0; 0], AbsTol = 1e-10);
            % The eigenvalues are mu +- i. The cubic terms add about 3*|U|^2
            % to the Jacobian, below 1e-20, so the match is limited by
            % roundoff and the 1e-9 margin is generous.
            testCase.verifySize(pt.Eigenvalues, [2 1]);
            for want = [mu + 1i, mu - 1i]
                testCase.verifyLessThan(min(abs(pt.Eigenvalues - want)), 1e-9);
            end
            testCase.verifyTrue(pt.Stable);
        end

        function theBranchHasOneHopfPointAtMuZero(testCase, Route, Evaluator)
            m = testCase.hopfModel(Route, Evaluator);
            eq = phasecont.equilibrium(m, [0.05; 0.05], ...
                Params = struct(mu = testCase.Mu0), Tol = 1e-12);
            br = phasecont.continuation(m, eq, Free = "mu", Direction = 1, ...
                MaxSteps = 60, Bounds = [-1 1], H0 = 0.01, Hmin = 1e-8, Hmax = 0.1, ...
                TolX = 1e-10, TolF = 1e-10, MaxNewton = 6);
            h = br.points("H");
            testCase.assertSize(h, [1 1]);
            testCase.verifySize(br.points("LP"), [0 1]);
            % The tolerances are those of ContinuationTest.test2HopfNormalFormL1Is2c,
            % which runs the same equations from a file: 1e-10 on mu and
            % omega, and on l1 = 2c = -2.
            testCase.verifyEqual(h.P(br.FreeIndex), 0, AbsTol = 1e-10);
            testCase.verifyEqual(h.Data.omega, 1, AbsTol = 1e-10);
            testCase.verifyEqual(h.U, [0; 0], AbsTol = 1e-10);
            testCase.verifyEqual(h.Data.coefficient, -2, AbsTol = 1e-10);
            testCase.verifyLessThan(h.Data.coefficient, 0);
        end

        function theCycleBranchHasTheCircleAmplitudeAndPeriod(testCase, Route)
            m = testCase.hopfModel(Route, "jit");
            [~, ~, lc] = testCase.diagram(m);
            testCase.verifyEqual(lc.Type, "LC");
            % Only points with mu above 0.05 are checked. Near the Hopf
            % point the amplitude sqrt(mu) is small and the first orbit is
            % the engine's starting guess.
            use = find(lc.Alpha > 0.05);
            testCase.assertGreaterThanOrEqual(numel(use), 3);
            % The cycles are stable (l1 < 0), as in CycleTest.
            testCase.verifyTrue(all(lc.Stable(use)));
            for i = reshape(use, 1, [])
                [t, x] = lc.cycle(i);
                radius = hypot(x(:, 1), x(:, 2));
                % The exact orbit is the circle r = sqrt(mu). With NTST = 20
                % and NCOL = 4 the base-point error of the collocation is
                % of order h^(NCOL+1) with h = 2*pi/20 in phase, about 3e-3
                % times the coefficient 1/5!, near 3e-5. RelTol 1e-3 leaves
                % a factor above 30.
                testCase.verifyEqual(max(radius), sqrt(lc.Alpha(i)), ...
                    "amplitude at point " + i, RelTol = 1e-3);
                testCase.verifyEqual(min(radius), sqrt(lc.Alpha(i)), ...
                    "minimum radius at point " + i, RelTol = 1e-3);
                % theta' = 1 gives the period 2*pi exactly. Its discretization error
                % has no closed form here. Gauss collocation is superconvergent
                % at the mesh points, of order h^(2*NCOL) with h = 2*pi/20 in
                % phase, which is below 9e-5 for leading constants under 1.
                % RelTol 1e-4 follows from that bound.
                testCase.verifyEqual(lc.Period(i), 2*pi, ...
                    "period at point " + i, RelTol = 1e-4);
                % The orbit closes, as in CycleTest.
                testCase.verifyEqual(x(end, :), x(1, :), AbsTol = 1e-8);
                testCase.verifyEqual(t(end), lc.Period(i), AbsTol = 1e-12);
            end
        end

        function aCpuEnsembleEndsOnTheCircle(testCase, Route)
            m = testCase.hopfModel(Route, "jit");
            mu = 0.25;
            % Four starts with radii 0.1, 1.80, 0.76 and 0.4, none at the
            % origin. The radial equation r' = r*(mu - r^2) has the stable
            % root sqrt(mu) = 0.5, with rate -2*mu = -0.5 there, so by
            % t = 80 the distance has shrunk by exp(-40).
            x0 = [0.1 1.5 -0.7 0.0; 0.0 1.0 0.3 -0.4];
            r = phasecont.ensemble(m, x0, struct(mu = mu), [0 80], ...
                Backend = "cpu", Precision = "double", ...
                Rtol = 1e-10, Atol = 1e-12, Hmax = Inf, MaxSteps = 100000, Bounds = Inf);
            testCase.verifyEqual(r.Label.Backend, "cpu");
            testCase.verifyEqual(r.Label.Precision, "double");
            testCase.verifyEqual(r.Status, repmat("ok", 4, 1));
            radius = hypot(r.Final(1, :), r.Final(2, :));
            % The radial flow contracts, so the integration error does not
            % grow with time. A pessimistic bound is a few hundred steps at
            % a local error of 1e-10, about 1e-7; AbsTol 1e-6 is ten times
            % that.
            testCase.verifyEqual(radius, sqrt(mu)*ones(1, 4), AbsTol = 1e-6);
        end

        function aSessionKeepsTheHashAndTheBranchPoints(testCase, Route)
            m = testCase.hopfModel(Route, "jit");
            [ep, h, lc] = testCase.diagram(m);
            file = fullfile(testCase.Dir, "routes_" + Route + ".pcsession.json");
            save(phasecont.Session(m, {ep, lc}), file);
            back = phasecont.Session.load(file);
            testCase.addTeardown(@() delete(back.Model));
            testCase.verifyEqual(back.Model.SourceSha256, m.SourceSha256);
            testCase.verifyEqual(back.Model.Variables, m.Variables);
            testCase.assertNumElements(back.Items, 2);
            % The file keeps every bit of the arrays (SessionTest checks the
            % same equalities), so the comparison is exact.
            b = back.Items{1};
            testCase.verifyEqual(b.Type, "EP");
            testCase.verifyEqual(b.Alpha, ep.Alpha);
            testCase.verifyEqual(b.U, ep.U);
            testCase.verifyEqual([b.Specials.Label], [ep.Specials.Label]);
            testCase.verifyEqual([b.Specials.Index], [ep.Specials.Index]);
            bh = b.points("H");
            testCase.assertSize(bh, [1 1]);
            testCase.verifyEqual(bh.P, h.P);
            testCase.verifyEqual(bh.U, h.U);
            testCase.verifyEqual(bh.Data.omega, h.Data.omega);
            c = back.Items{2};
            testCase.verifyEqual(c.Type, "LC");
            testCase.verifyEqual(c.Alpha, lc.Alpha);
            testCase.verifyEqual(c.Period, lc.Period);
            testCase.verifyEqual(c.U, lc.U);
        end

        % Equation text with other model kinds

        function aMapBuiltFromEquationsHasTheLogisticFixedPoint(testCase)
            % x(t+1) = r*x*(1-x) has the fixed point 1 - 1/r = 0.6 for
            % r = 2.5, with multiplier r*(1 - 2*x) = 2.5*(1 - 1.2) = -0.5.
            m = testCase.track(phasecont.Model.fromEquations( ...
                "x(t+1) = r*x*(1 - x)", Params = struct(r = 2.5), ...
                Init = struct(x = 0.2), Evaluator = "jit"));
            testCase.verifyTrue(m.IsMap);
            pt = phasecont.equilibrium(m, 0.5, Params = struct(r = 2.5), ...
                Tol = 1e-12);
            % Newton is asked for 1e-12; the Jacobian is -0.5, so the
            % position is within 1e-10 and the multiplier within 1e-9.
            testCase.verifyEqual(pt.U, 0.6, AbsTol = 1e-10);
            testCase.verifyEqual(real(pt.Eigenvalues(:)), -0.5, AbsTol = 1e-9);
            testCase.verifyEqual(imag(pt.Eigenvalues(:)), 0);
            testCase.verifyTrue(pt.Stable);
        end

        function aDelayModelBuiltFromEquationsHasTheHutchinsonHopfPoint(testCase)
            % x' = r*x*(1 - delay(x, tau)) has the equilibrium x = 1 and the
            % linearization u' = -r*u(t - tau). With tau = 1 the Hopf point
            % is at r = pi/2 with omega = pi/2 (SPEC 8e test 1 and
            % DelayBranchTest.hutchinsonHasOneHopfPoint, which use 1e-9).
            m = testCase.track(phasecont.Model.fromEquations( ...
                "x' = r*x*(1 - delay(x, tau))", ...
                Params = struct(r = 1.3, tau = 1), Init = struct(x = 1), ...
                Evaluator = "jit"));
            testCase.verifyTrue(m.IsDelay);
            br = phasecont.continuation(m, 1, Free = "r", ...
                Roots = struct(N = 30, ReMin = -0.5), Bounds = [1.2 2.0], ...
                Direction = 1, Hmax = 0.05);
            h = br.points("H");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.P(br.FreeIndex), pi/2, AbsTol = 1e-9);
            testCase.verifyEqual(h.Data.omega, pi/2, AbsTol = 1e-9);
        end

        function anAuxLineAndAnOnlyLineReachTheOutputTable(testCase)
            % x' = -a*x gives x(t) = x0*exp(-a*t), and the aux quantity
            % w = a*x follows it. With a = 0.5, x0 = 2 and t = 1,
            % x = 2*exp(-0.5) and w = exp(-0.5).
            m = testCase.track(phasecont.Model.fromEquations( ...
                ["x' = -a*x"; "aux w = a*x"; "only t,x,w"], ...
                Params = struct(a = 0.5), Init = struct(x = 2), ...
                Evaluator = "jit"));
            testCase.verifyEqual(m.AuxNames, "w");
            tr = phasecont.simulate(m, 2, [0 1], RelTol = 1e-10, AbsTol = 1e-12, MaxSteps = 100000, Hmax = Inf);
            out = tr.Output;
            testCase.verifyEqual(string(out.Properties.VariableNames), ...
                ["t" "x" "w"]);
            % RelTol 1e-10 over one time unit of a decaying solution: the
            % error stays near 1e-10, and 1e-8 leaves two decades.
            testCase.verifyEqual(out.x(end), 2*exp(-0.5), RelTol = 1e-8);
            testCase.verifyEqual(out.w(end), exp(-0.5), RelTol = 1e-8);
            % The aux value is a*x at every row, up to one multiplication.
            testCase.verifyEqual(out.w, 0.5*out.x, RelTol = 1e-14);
        end

        function anArrayBlockBuiltFromEquationsHasThreeDecayRates(testCase)
            % The block makes x1' = -k*x1, x2' = -k*x2 and x3' = -k*x3. The
            % origin is the equilibrium and the Jacobian is -k times the
            % identity, so every eigenvalue is -k = -0.5.
            m = testCase.track(phasecont.Model.fromEquations( ...
                ["%[1..3]"; "x[j]' = -k*x[j]"; "%"], ...
                Params = struct(k = 0.5), ...
                Init = struct(x1 = 1, x2 = 2, x3 = 3), Evaluator = "jit"));
            testCase.verifyEqual(m.Variables, ["x1" "x2" "x3"]);
            pt = phasecont.equilibrium(m, [1; 1; 1], Params = struct(k = 0.5), ...
                Tol = 1e-12);
            testCase.verifyEqual(pt.U, zeros(3, 1), AbsTol = 1e-10);
            testCase.verifyEqual(sort(real(pt.Eigenvalues)), ...
                -0.5*ones(3, 1), AbsTol = 1e-9);
            testCase.verifyEqual(imag(pt.Eigenvalues), zeros(3, 1), AbsTol = 1e-9);
        end
    end
end
