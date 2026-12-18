classdef ImportFunctionTest < matlab.unittest.TestCase
    % Model.fromFunction and Model.fromFile on code that uses if, for, calls
    % to your own functions and captured values. The engine translates the
    % text and never calls the function, so each construct has an oracle
    % test: the translated model's right-hand side against the original
    % function at seeded random states and parameters. The suite needs the
    % MEX binary. The test functions are our own.

    properties
        Dir
    end

    properties (TestParameter)
        Evaluator = {"jit", "fallback"}
    end

    methods (TestClassSetup)
        function setup(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
        end
    end

    methods (TestMethodSetup)
        function folder(testCase)
            t = testCase.applyFixture( ...
                matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Dir = t.Folder;
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(t.Folder));
        end
    end

    methods
        function f = write(testCase, name, text, sub)
            d = testCase.Dir;
            if nargin > 3
                d = fullfile(d, sub);
                if ~isfolder(d)
                    mkdir(d);
                end
            end
            f = fullfile(d, name);
            fid = fopen(f, "w", "n", "UTF-8");
            fwrite(fid, char(strjoin(string(text), newline) + newline), "char");
            fclose(fid);
            rehash;
        end

        function m = track(testCase, m)
            testCase.addTeardown(@() delete(m));
        end

        function id = idOf(~, fcn)
            id = "";
            try
                fcn();
            catch e
                id = string(e.identifier);
            end
        end

        function msg = messageOf(~, fcn)
            msg = "";
            try
                fcn();
            catch e
                msg = string(e.message);
            end
        end

        function oracle(testCase, m, ref, n, p, tol)
            % The model's rhs against the original function at 60 random points.
            if nargin < 6
                tol = 0;
            end
            rng(1);
            for k = 1:60
                x = 4*rand(n, 1) - 2;
                t = 3*rand;
                dm = m.rhs(x, p, t);
                if isempty(p)
                    dr = ref(t, x);
                else
                    dr = ref(t, x, p);
                end
                testCase.verifyEqual(dm(:), dr(:), ...
                    sprintf("at x = [%s], t = %g", num2str(x.'), t), ...
                    RelTol = tol, AbsTol = tol);
            end
        end

        function bitOracle(testCase, m, ref, n, p, scale)
            % The model's rhs against the original function at 80 seeded points in
            % [-scale, scale], the same 64 bits in every element.
            rng(2);
            for k = 1:80
                x = scale*(2*rand(n, 1) - 1);
                t = 3*rand;
                dm = m.rhs(x, p, t);
                if isempty(p)
                    dr = ref(t, x);
                else
                    dr = ref(t, x, p);
                end
                testCase.verifyTrue(isequal(typecast(double(dm(:)), "uint64"), ...
                    typecast(double(dr(:)), "uint64")), ...
                    sprintf("at x = [%s], t = %g: model [%s], MATLAB [%s]", ...
                    num2str(x.', 17), t, num2str(dm(:).', 17), num2str(dr(:).', 17)));
            end
        end
    end

    methods (Test)
        % L1: if, elseif, else

        function ifElseOnTheState(testCase, Evaluator)
            f = testCase.write("ifn_branch.m", [
                "function dydt = ifn_branch(t, y, p)"
                "a = p(1)*y(1);"
                "if y(1) > 0"
                "    a = -y(1);"
                "end"
                "dydt = [y(2); a - y(2)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                Params = struct(k = 2), StateNames = ["u" "v"], ...
                Evaluator = Evaluator));
            testCase.oracle(m, @ifn_branch, 2, 2);
        end

        function elseifChainAndReturn(testCase)
            f = testCase.write("ifn_chain.m", [
                "function dydt = ifn_chain(t, y)"
                "if y(1) < -1"
                "    dydt = [0; 0];"
                "    return"
                "elseif y(1) < 0"
                "    c = 2;"
                "else"
                "    c = 3;"
                "end"
                "dydt = [y(2); -c*y(1)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"]));
            testCase.oracle(m, @ifn_chain, 2, []);
        end

        function aVariableSetInOneArmOnlyIsRefusedWhenRead(testCase)
            f = testCase.write("ifn_poison.m", [
                "function dydt = ifn_poison(t, y)"
                "if y(1) > 0"
                "    c = 2;"
                "end"
                "dydt = -c*y(1);"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = 1, StateNames = "u");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:undeclared");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "line"));
        end

        % L2: for loops with known bounds

        function aForLoopIsUnrolled(testCase)
            f = testCase.write("ifn_loop.m", [
                "function dydt = ifn_loop(t, y)"
                "dydt = zeros(3, 1);"
                "for i = 1:3"
                "    dydt(i) = -0.5*i*y(i);"
                "end"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 2; 3]));
            testCase.oracle(m, @ifn_loop, 3, []);
        end

        function aForLoopBoundThatMayBeFractionalIsRefusedWithAPosition(testCase)
            f = testCase.write("ifn_dynloop.m", [
                "function dydt = ifn_dynloop(t, y)"
                "s = 0;"
                "for i = 1:y(1)"
                "    s = s + i;"
                "end"
                "dydt = -s;"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = 1, StateNames = "u");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "line 3"));
            testCase.verifyTrue(contains(msg, "floor"));
        end

        % L3: loops whose trip count depends on the state, t or a parameter

        function aWhileLoopOnTheStateHalvesUntilItStops(testCase, Evaluator)
            f = testCase.write("ifn_halve.m", [
                "function dydt = ifn_halve(t, y)"
                "z = abs(y(1)) + 1;"
                "k = 0;"
                "while z > 1.5"
                "    z = z/2;"
                "    k = k + 1;"
                "end"
                "dydt = [z; k + y(2)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.verifyTrue(contains(m.Source, "lp1v1"));
            testCase.oracle(m, @ifn_halve, 2, []);
        end

        function aForLoopWithAWholeStateBoundMatchesMatlab(testCase, Evaluator)
            f = testCase.write("ifn_forbound.m", [
                "function dydt = ifn_forbound(t, y)"
                "s = 0;"
                "for i = 1:ceil(abs(y(1))*3)"
                "    s = s + y(2)/i;"
                "end"
                "dydt = [s; i0(y)];"
                "end"
                "function r = i0(y)"
                "r = -y(1);"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 1], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.oracle(m, @ifn_forbound, 2, []);
        end

        function breakAndContinueUnderAStateConditionMatchMatlab(testCase, Evaluator)
            f = testCase.write("ifn_brk.m", [
                "function dydt = ifn_brk(t, y)"
                "s = 0;"
                "for i = 1:8"
                "    if s > abs(y(1))"
                "        break"
                "    end"
                "    if y(2) < 0.1*i"
                "        continue"
                "    end"
                "    s = s + 0.25*i;"
                "end"
                "dydt = [s; y(2)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 1], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.oracle(m, @ifn_brk, 2, []);
        end

        function aCarriedVectorAndTimeInTheConditionMatchMatlab(testCase, Evaluator)
            f = testCase.write("ifn_vecloop.m", [
                "function dydt = ifn_vecloop(t, y, p)"
                "r = [abs(y(1)) + 0.5; 1];"
                "while r(1)*r(1) < 2 + t"
                "    r = [r(1)*p(1); r(2) + 1];"
                "end"
                "dydt = r;"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 1], ...
                Params = struct(g = 1.5), StateNames = ["u" "v"], ...
                Evaluator = Evaluator));
            testCase.oracle(m, @ifn_vecloop, 2, 1.5);
        end

        function aLoopThatDoesNotEndIsAnEngineErrorNotAHang(testCase, Evaluator)
            f = testCase.write("ifn_spin.m", [
                "function dydt = ifn_spin(t, y)"
                "r = y(1);"
                "while r > 0"
                "    r = r + 1;"
                "end"
                "dydt = r;"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = 1, ...
                StateNames = "u", Evaluator = Evaluator));
            fcn = @() m.rhs(1, [], 0);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:engine:numeric");
            testCase.verifyEqual(m.rhs(-1, [], 0), -1);
        end

        function aNaNInTheConditionIsAnEngineError(testCase, Evaluator)
            f = testCase.write("ifn_nancond.m", [
                "function dydt = ifn_nancond(t, y)"
                "r = floor(abs(y(1)));"
                "while r"
                "    r = r - 1;"
                "end"
                "dydt = r + y(1);"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = 1, ...
                StateNames = "u", Evaluator = Evaluator));
            testCase.verifyEqual(m.rhs(2.5, [], 0), 2.5);
            fcn = @() m.rhs(NaN, [], 0);
            testCase.verifyNotEqual(testCase.idOf(fcn), "");
        end

        function ReturnInsideARunTimeLoopIsRefusedWithAPosition(testCase)
            f = testCase.write("ifn_retloop.m", [
                "function dydt = ifn_retloop(t, y)"
                "r = 0;"
                "while r < abs(y(1))"
                "    r = r + 1;"
                "    if r > 2"
                "        return"
                "    end"
                "end"
                "dydt = r;"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = 1, StateNames = "u");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "line 6"));
        end

        function moreThanNineCarriedValuesAreRefused(testCase)
            names = "a" + (1:10);
            body = [names(:) + " = 0;"
                "while a1 < abs(y(1))"
                names(:) + " = " + names(:) + " + 1;"
                "end"
                "dydt = " + strjoin(names, " + ") + ";"];
            f = testCase.write("ifn_wide.m", [
                "function dydt = ifn_wide(t, y)"
                body
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = 1, StateNames = "u");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "10"));
        end

        % L3: model names that are spelled like the inputs of a loop function

        function aParameterNamedArg1IsNotTheInputOfALoop(testCase, Evaluator)
            f = testCase.write("ifn_pa1.m", [
                "function dydt = ifn_pa1(t, y, p)"
                "x = abs(y(1));"
                "k = 0;"
                "while x < 30"
                "    x = x*1.5 + p(1) + 1;"
                "    k = k + 1;"
                "end"
                "dydt = [x; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                Params = struct(arg1 = 2), StateNames = ["u" "v"], ...
                Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_pa1, 2, 2, 4);
        end

        function parametersNamedArg1AndArg2InTheOtherOrderKeepTheirPlaces(testCase, Evaluator)
            f = testCase.write("ifn_pa2.m", [
                "function dydt = ifn_pa2(t, y, p)"
                "x = abs(y(1));"
                "k = 0;"
                "while x < p(1)*4 + t"
                "    x = x + abs(p(2)) + 0.3;"
                "    k = k + 1;"
                "end"
                "dydt = [x; k + p(1)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                Params = struct(arg2 = 0.5, arg1 = 3), StateNames = ["u" "v"], ...
                Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_pa2, 2, [0.5; 3], 4);
        end

        function statesNamedArg1AndArg2AreStates(testCase, Evaluator)
            f = testCase.write("ifn_sa.m", [
                "function dydt = ifn_sa(t, y)"
                "x = abs(y(1));"
                "k = 0;"
                "while x < 30"
                "    x = x*1.5 + abs(y(2))*0.01 + 1;"
                "    k = k + 1;"
                "end"
                "dydt = [x; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["arg1" "arg2"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_sa, 2, [], 4);
        end

        function aVariableNamedArg1InALoopIsNotTheInput(testCase, Evaluator)
            f = testCase.write("ifn_va.m", [
                "function dydt = ifn_va(t, y)"
                "arg1 = y(2)*3;"
                "arg2 = 0.5;"
                "x = abs(y(1));"
                "k = 0;"
                "while x < 30"
                "    x = x*1.5 + arg1*arg1*0.01 + arg2 + 1;"
                "    k = k + 1;"
                "end"
                "dydt = [x; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_va, 2, [], 4);
        end

        function aVariableNamedArg1InAHelperOfALoopModel(testCase, Evaluator)
            testCase.write("ifn_h56.m", [
                "function r = ifn_h56(x)"
                "lp1v1 = x*3;"
                "lp1v2 = lp1v1 + 1;"
                "arg1 = lp1v2 - 2;"
                "r = arg1*lp1v1;"
                "end"]);
            f = testCase.write("ifn_hm.m", [
                "function dydt = ifn_hm(t, y)"
                "x = abs(y(1));"
                "while x < 12"
                "    x = x + 1.7 + abs(y(2));"
                "end"
                "r = ifn_h56(x);"
                "dydt = [r; x];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_hm, 2, [], 4);
        end

        function aVariableNamedArg1NextToARecursiveFunction(testCase, Evaluator)
            testCase.write("ifn_pw.m", [
                "function r = ifn_pw(x)"
                "if x < 1"
                "    r = x;"
                "else"
                "    r = 0.5*ifn_pw(x*0.5);"
                "end"
                "end"]);
            f = testCase.write("ifn_rv.m", [
                "function dydt = ifn_rv(t, y)"
                "arg1 = y(2)*2;"
                "dydt = [ifn_pw(abs(y(1))) + arg1; y(1)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.verifyTrue(contains(m.Source, "ifn_pw("));
            testCase.bitOracle(m, @ifn_rv, 2, [], 40);
        end

        function aVariableNamedArg01AndOneAndItsRenamedSpelling(testCase, Evaluator)
            f = testCase.write("ifn_a01.m", [
                "function dydt = ifn_a01(t, y)"
                "arg01 = y(2);"
                "arg1_ = y(1)*2;"
                "arg1 = y(2)*3;"
                "x = abs(y(1));"
                "while x < 30"
                "    x = x*1.5 + arg01 + arg1_*0.01 + 1;"
                "end"
                "dydt = [x; arg01 + arg1 - arg1_];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            % The loop does not end where abs(y(2)) is small and y(2) is negative, so the
            % points keep y(2) positive.
            rng(3);
            for k = 1:60
                x = [4*rand - 2; 2*rand + 0.1];
                dm = m.rhs(x, [], 0);
                dr = ifn_a01(0, x);
                testCase.verifyTrue(isequal(typecast(dm(:), "uint64"), ...
                    typecast(dr(:), "uint64")), sprintf("at x = [%s]", num2str(x.')));
            end
        end

        % L3: the variable of a for loop that the body assigns

        function theLoopVariableKeepsTheValueTheBodyGaveIt(testCase, Evaluator)
            f = testCase.write("ifn_lv1.m", [
                "function dydt = ifn_lv1(t, y)"
                "acc = 0;"
                "for k = 1:6"
                "    if y(1)*k > 8"
                "        break"
                "    end"
                "    k = k*2;"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv1, 2, [], 4);
            testCase.verifyEqual(m.rhs([0.5; 0], [], 0), [42; 12]);
            testCase.verifyEqual(m.rhs([9; 0], [], 0), [0; 1]);
        end

        function aLoopVariableAssignedOnSomeTripsOnly(testCase, Evaluator)
            f = testCase.write("ifn_lv2.m", [
                "function dydt = ifn_lv2(t, y)"
                "acc = 0;"
                "for k = 1:6"
                "    if y(1)*k > 8"
                "        break"
                "    end"
                "    if y(2) > 0.5*k"
                "        k = k + 10;"
                "    end"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv2, 2, [], 4);
        end

        function aLoopVariableAssignedBeforeContinue(testCase, Evaluator)
            f = testCase.write("ifn_lv3.m", [
                "function dydt = ifn_lv3(t, y)"
                "acc = 0;"
                "for k = 1:6"
                "    if y(2)*k > 3"
                "        k = k + 100;"
                "        continue"
                "    end"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv3, 2, [], 4);
        end

        function aLoopVariableAssignedInANestedIfBeforeABreak(testCase, Evaluator)
            f = testCase.write("ifn_lv4.m", [
                "function dydt = ifn_lv4(t, y)"
                "acc = 0;"
                "for k = 1:5"
                "    if y(1) > k"
                "        if y(2) > 1"
                "            k = k*3;"
                "        end"
                "    end"
                "    if acc > y(1)*4"
                "        break"
                "    end"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv4, 2, [], 8);
        end

        function aLoopVariableAssignedThenBreak(testCase, Evaluator)
            f = testCase.write("ifn_lv5.m", [
                "function dydt = ifn_lv5(t, y)"
                "acc = 0;"
                "for k = 1:4"
                "    k = k + 1;"
                "    if acc > y(1)"
                "        break"
                "    end"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv5, 2, [], 4);
        end

        function aLoopVariableAfterAnEmptyRangeIsNotTranslated(testCase)
            % MATLAB leaves k as an empty array after a loop with zero trips, so a range that
            % depends on the state has no value for k afterwards.
            f = testCase.write("ifn_lv6.m", [
                "function dydt = ifn_lv6(t, y)"
                "acc = 0;"
                "for k = 1:floor(abs(y(1)))"
                "    k = k*2;"
                "    acc = acc + k;"
                "end"
                "dydt = [acc; k];"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = [1; 0], StateNames = ["u" "v"]);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:undeclared");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "line 3"));
        end

        function aLoopVariableThatDoesNotFitIsRefusedWhereItIsRead(testCase)
            names = "c" + (1:8);
            body = [names(:) + " = 0;"
                "for k = 1:6"
                "    if y(1)*k > 8"
                "        break"
                "    end"
                "    k = k*2;"
                names(:) + " = " + names(:) + " + k;"
                "end"];
            f = testCase.write("ifn_lv7.m", [
                "function dydt = ifn_lv7(t, y)"
                body
                "dydt = [" + strjoin(names, " + ") + "; 0];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"]));
            testCase.bitOracle(m, @ifn_lv7, 2, [], 4);
            g = testCase.write("ifn_lv8.m", [
                "function dydt = ifn_lv8(t, y)"
                body
                "dydt = [k + " + strjoin(names, " + ") + "; 0];"
                "end"]);
            fcn = @() phasecont.Model.fromFile(g, Init = [1; 0], StateNames = ["u" "v"]);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "`k`") && contains(msg, "9") && contains(msg, "line"));
        end

        function writingIntoTheStateVectorInARunTimeLoopSaysSo(testCase)
            f = testCase.write("ifn_wy.m", [
                "function dydt = ifn_wy(t, y)"
                "n = 0;"
                "while y(1) < 10"
                "    y = y*1.5 + 1;"
                "    n = n + 1;"
                "end"
                "dydt = [y(1) + y(2); n];"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = [1; 0], StateNames = ["u" "v"]);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "`y` is the state vector (or an element of it)"), msg);
            testCase.verifyTrue(contains(msg, "assigned inside a `while` loop"), msg);
            testCase.verifyTrue(contains(msg, "line 3"), msg);
            testCase.verifyFalse(contains(msg, "all have a value"), msg);
        end

        function aLoopVariableTheBodyMakesAVectorIsRefusedOnlyWhenRead(testCase, Evaluator)
            f = testCase.write("ifn_lv9.m", [
                "function dydt = ifn_lv9(t, y)"
                "acc = 0;"
                "for k = 1:6"
                "    if y(1)*k > 8"
                "        break"
                "    end"
                "    k = [k; 2*k];"
                "    acc = acc + k(1) + k(2);"
                "end"
                "dydt = [acc; 0];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"], Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_lv9, 2, [], 4);
            g = testCase.write("ifn_lv10.m", [
                "function dydt = ifn_lv10(t, y)"
                "acc = 0;"
                "for k = 1:6"
                "    if y(1)*k > 8"
                "        break"
                "    end"
                "    k = [k; 2*k];"
                "    acc = acc + k(1) + k(2);"
                "end"
                "dydt = [acc; k(1)];"
                "end"]);
            fcn = @() phasecont.Model.fromFile(g, Init = [1; 0], StateNames = ["u" "v"]);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "`k`") && contains(msg, "vector"), msg);
        end

        function aParameterNamedArg1NextToAVariableNamedArg1Underscore(testCase, Evaluator)
            f = testCase.write("ifn_pu.m", [
                "function dydt = ifn_pu(t, y, p)"
                "arg1_ = y(1)*2;"
                "dydt = [arg1_ + p(1); y(2)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                Params = struct(arg1 = 0.5), StateNames = ["u" "v"], ...
                Evaluator = Evaluator));
            testCase.bitOracle(m, @ifn_pu, 2, 0.5, 4);
        end

        function aForLoopVariableAfterAnEmptyRangeIsZeroByZeroInMatlab(testCase)
            % Measured: MATLAB sets the loop variable to [] (0-by-0), also when it had a value.
            for k = 1:0 %#ok<*FORPF>
            end
            testCase.verifyEqual(size(k), [0 0]);
            k = 7;
            for k = 1:0
            end
            testCase.verifyEqual(size(k), [0 0]);
        end

        function aFunctionOnThePathIsReadAsText(testCase)
            testCase.write("ifn_sat.m", [
                "function r = ifn_sat(x, lo, hi)"
                "r = min(max(x, lo), hi);"
                "end"]);
            h = @(t, x) -ifn_sat(x(1), -1, 1);
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 0.5, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function aLocalFunctionOfTheEntryFile(testCase)
            f = testCase.write("ifn_local.m", [
                "function dydt = ifn_local(t, y)"
                "dydt = [y(2); -sq(y(1)) - y(2)];"
                "end"
                "function r = sq(x)"
                "r = x*x*x;"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 0], ...
                StateNames = ["u" "v"]));
            testCase.oracle(m, @ifn_local, 2, []);
        end

        function aPrivateFunctionIsFoundNextToTheCaller(testCase)
            testCase.write("ifn_priv.m", [
                "function r = ifn_priv(x)"
                "r = 3*x;"
                "end"], "private");
            f = testCase.write("ifn_usepriv.m", [
                "function dydt = ifn_usepriv(t, y)"
                "dydt = -ifn_priv(y(1));"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = 1, ...
                StateNames = "u"));
            testCase.verifyEqual(m.rhs(2), -6);
        end

        function aPrivateFunctionCanCallAnotherPrivateFunction(testCase)
            % MATLAB lets the files of one private folder call each other.
            testCase.write("ifn_p2.m", [
                "function r = ifn_p2(x)"
                "r = x*x;"
                "end"], "private");
            testCase.write("ifn_p1.m", [
                "function r = ifn_p1(x)"
                "r = 3*x + ifn_p2(x);"
                "end"], "private");
            f = testCase.write("ifn_usep1.m", [
                "function dydt = ifn_usep1(t, y)"
                "dydt = [ifn_p1(y(1)); y(2)];"
                "end"]);
            m = testCase.track(phasecont.Model.fromFile(f, Init = [1; 1], ...
                StateNames = ["u" "v"]));
            testCase.verifyEqual(m.rhs([2; 5]), [10; 5]);
        end

        function aFunctionCalledByAFunctionIsFound(testCase)
            testCase.write("ifn_inner.m", [
                "function r = ifn_inner(x)"
                "r = x^2;"
                "end"]);
            testCase.write("ifn_outer.m", [
                "function r = ifn_outer(x)"
                "r = ifn_inner(x) + 1;"
                "end"]);
            h = @(t, x) -ifn_outer(x(1));
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function aRecursiveFunctionBecomesARecursiveOdeFunction(testCase)
            testCase.write("ifn_fact.m", [
                "function r = ifn_fact(n)"
                "if n <= 1"
                "    r = 1;"
                "else"
                "    r = n*ifn_fact(n - 1);"
                "end"
                "end"]);
            h = @(t, x) -x(1)/ifn_fact(4);
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function mutuallyRecursiveFunctionsEndTheScan(testCase)
            testCase.write("ifn_even.m", [
                "function r = ifn_even(n)"
                "if n <= 0"
                "    r = 1;"
                "else"
                "    r = ifn_odd(n - 1);"
                "end"
                "end"]);
            testCase.write("ifn_odd.m", [
                "function r = ifn_odd(n)"
                "if n <= 0"
                "    r = 0;"
                "else"
                "    r = ifn_even(n - 1);"
                "end"
                "end"]);
            h = @(t, x) -x(1)*(1 + ifn_even(4));
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function aCapturedAnonymousFunctionIsTranslated(testCase)
            g = @(x) x.^2 + 1; %#ok<NASGU>
            h = @(t, x) -g(x(1));
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function aCapturedAnonymousFunctionKeepsItsOwnCaptures(testCase)
            a = 3; %#ok<NASGU>
            g = @(x) a*x;
            h = @(t, x) -g(x(1));
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, []);
        end

        function aCapturedHandleToAPathFunction(testCase)
            testCase.write("ifn_cube.m", [
                "function r = ifn_cube(x)"
                "r = x^3;"
                "end"]);
            s = @ifn_cube; %#ok<NASGU>
            h = @(t, x) -s(x(1));
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1.5, ...
                StateNames = "x"));
            testCase.oracle(m, h, 1, [], 1e-13);
        end

        function aHandleToALocalFunctionOfAFileIsTranslated(testCase)
            testCase.write("ifn_mk.m", [
                "function h = ifn_mk()"
                "h = @ifn_mklocal;"
                "end"
                "function dydt = ifn_mklocal(t, y)"
                "dydt = -2*y(1);"
                "end"]);
            h = ifn_mk();
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x"));
            testCase.verifyEqual(m.rhs(3), -6);
        end

        function theHandleIsNeverCalled(testCase)
            testCase.write("ifn_probe.m", [
                "function r = ifn_probe(x)"
                "r = 2*x;"
                "end"]);
            h = @(t, x) -ifn_probe(x(1));
            profile clear
            profile on
            m = phasecont.Model.fromFunction(h, Init = 1, StateNames = "x");
            profile off
            testCase.addTeardown(@() delete(m));
            info = profile("info");
            names = string({info.FunctionTable.FunctionName});
            testCase.verifyFalse(any(contains(names, "ifn_probe")));
        end

        function anUnknownFunctionIsNamed(testCase)
            fcn = @() phasecont.Model.fromFunction( ...
                @(t, x) ifn_nowhere(x(1)), Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "ifn_nowhere"));
        end

        function aScriptIsNotAFunction(testCase)
            testCase.write("ifn_script.m", ["a = 1;" "b = 2;"]);
            fcn = @() phasecont.Model.fromFunction( ...
                @(t, x) ifn_script(x(1)), Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "ifn_script"));
        end

        function anErrorInYourOwnFileNamesTheFile(testCase)
            testCase.write("ifn_bad.m", [
                "function r = ifn_bad(x)"
                "r = x;"
                "switch x"
                "    case 1"
                "        r = 2;"
                "end"
                "end"]);
            fcn = @() phasecont.Model.fromFunction( ...
                @(t, x) ifn_bad(x(1)), Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "ifn_bad.m"), msg);
            testCase.verifyTrue(contains(msg, "line 3"), msg);
        end

        function tooManyFunctionFilesAreRefused(testCase)
            n = 34;
            for k = 1:n
                if k < n
                    body = sprintf("r = ifn_c%d(x);", k + 1);
                else
                    body = "r = x;";
                end
                testCase.write(sprintf("ifn_c%d.m", k), [
                    sprintf("function r = ifn_c%d(x)", k)
                    body
                    "end"]);
            end
            fcn = @() phasecont.Model.fromFunction( ...
                @(t, x) ifn_c1(x(1)), Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:tooLarge");
        end

        function aFileOverTheSizeCapIsRefusedBeforeItIsRead(testCase)
            f = testCase.write("ifn_huge.m", ["function r = ifn_huge(x)" "r = x;" "end"]);
            fid = fopen(f, "a");
            fwrite(fid, repmat('%', 1, round(1.1*2^20)), "char");
            fclose(fid);
            fcn = @() phasecont.Model.fromFunction( ...
                @(t, x) ifn_huge(x(1)), Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:tooLarge");
        end

        % L5: captured values as parameters

        function capturedValuesAreConstantsByDefault(testCase)
            k = 0.3; %#ok<NASGU>
            m = testCase.track(phasecont.Model.fromFunction( ...
                @(t, x) -k*x(1), Init = 1, StateNames = "x"));
            testCase.verifyEmpty(m.Parameters);
        end

        function capturedValuesBecomeParametersOnRequest(testCase)
            k = 0.3;
            h = @(t, x) -k*x(1);
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x", CapturedAsParams = true));
            testCase.verifyEqual(m.Parameters, "k");
            testCase.verifyEqual(m.ParameterValues, 0.3);
            testCase.verifyEqual(m.rhs(2), -0.6, AbsTol = 1e-15);
            k = 0.8;
            h2 = @(t, x) -k*x(1);
            testCase.verifyEqual(m.rhs(2, 0.8), h2(0, 2), AbsTol = 1e-15);
        end

        function aCapturedVectorGivesOneParameterPerElementRead(testCase)
            A = [1 2 5];
            h = @(t, x) -A(1)*x(1) - A(3)*x(1);
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 1, ...
                StateNames = "x", CapturedAsParams = true));
            testCase.verifyEqual(m.Parameters, ["A_1" "A_3"]);
            testCase.verifyEqual(m.ParameterValues, [1; 5]);
        end

        function paramsFieldsComeBeforeCapturedParameters(testCase)
            k = 0.3; %#ok<NASGU>
            m = testCase.track(phasecont.Model.fromFunction( ...
                @(t, x, p) -k*x(1) - p(1)*x(1), Init = 1, StateNames = "x", ...
                Params = struct(c = 2), CapturedAsParams = true));
            testCase.verifyEqual(m.Parameters, ["c" "k"]);
            testCase.verifyEqual(m.ParameterValues, [2; 0.3]);
        end

        function aNameListConvertsOnlyThoseNames(testCase)
            k = 0.3; a = 2; %#ok<NASGU>
            m = testCase.track(phasecont.Model.fromFunction( ...
                @(t, x) -k*a*x(1), Init = 1, StateNames = "x", ...
                CapturedAsParams = "k"));
            testCase.verifyEqual(m.Parameters, "k");
            testCase.verifyEqual(m.rhs(1), -0.6, AbsTol = 1e-15);
        end

        function anUnknownNameInTheListIsABadOption(testCase)
            k = 0.3; %#ok<NASGU>
            fcn = @() phasecont.Model.fromFunction(@(t, x) -k*x(1), ...
                Init = 1, StateNames = "x", CapturedAsParams = "zzz");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:model:badOption");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "zzz"));
        end

        function aBadValueIsABadOption(testCase)
            k = 0.3; %#ok<NASGU>
            fcn = @() phasecont.Model.fromFunction(@(t, x) -k*x(1), ...
                Init = 1, StateNames = "x", CapturedAsParams = 3);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:model:badOption");
        end

        function aParamsFieldWithTheNameOfACaptureIsACollision(testCase)
            k = 0.3; %#ok<NASGU>
            fcn = @() phasecont.Model.fromFunction(@(t, x, p) -k*x(1) - p(1), ...
                Init = 1, StateNames = "x", Params = struct(k = 1), ...
                CapturedAsParams = true);
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:nameCollision");
        end

        function aCaptureUsedAsALoopBoundStaysAConstantWithAWarning(testCase)
            n = 3;
            h = @(t, x) -sum_n(x(1), n);
            testCase.write("sum_n.m", [
                "function r = sum_n(x, n)"
                "r = 0;"
                "for i = 1:n"
                "    r = r + x;"
                "end"
                "end"]);
            testCase.verifyWarning(@() testCase.track(phasecont.Model.fromFunction( ...
                h, Init = 1, StateNames = "x", CapturedAsParams = true)), ...
                "phasecont:import:warning");
        end

        function fromFileHasNoCapturedAsParams(testCase)
            f = testCase.write("ifn_nocap.m", [
                "function dydt = ifn_nocap(t, y)"
                "dydt = -y(1);"
                "end"]);
            fcn = @() phasecont.Model.fromFile(f, Init = 1, ...
                StateNames = "x", CapturedAsParams = true);
            testCase.verifyNotEmpty(testCase.idOf(fcn));
        end

        function continuationCanVaryACapturedParameter(testCase)
            k = 0;
            h = @(t, x) k - x(1) - x(1)^3;
            m = testCase.track(phasecont.Model.fromFunction(h, Init = 0, ...
                StateNames = "x", CapturedAsParams = true));
            eq = phasecont.equilibrium(m, 0);
            br = phasecont.continuation(m, eq, Free = "k", Direction = 1, ...
                MaxSteps = 30, Bounds = [-1 2]);
            testCase.verifyGreaterThan(numel(br.Alpha), 3);
            testCase.verifyGreaterThan(max(br.Alpha), 0.5);
            x = br.U(:, 1);
            testCase.verifyEqual(br.Alpha(:), x + x.^3, AbsTol = 1e-7);
        end

        % The request

        function aPlainHandleSendsTheOldRequestKeys(testCase)
            k = 0.3; %#ok<NASGU>
            [~, opts] = phasecont.internal.importRequest( ...
                @(t, x) -k*x(1), 1, struct(), "x", "");
            testCase.verifyFalse(contains(opts, "functions"));
            testCase.verifyFalse(contains(opts, "entry"));
            testCase.verifyFalse(contains(opts, "captured_as_params"));
            testCase.verifyFalse(contains(opts, "orient"));
            testCase.verifyFalse(contains(opts, "class"));
        end

        function aRowVectorAndALogicalCaptureCarryTheirShape(testCase)
            A = [1 2 3]; b = true; %#ok<NASGU>
            [~, opts] = phasecont.internal.importRequest( ...
                @(t, x) A(2)*x(1)*b, 1, struct(), "x", "");
            testCase.verifyTrue(contains(opts, """orient"":""row"""), opts);
            testCase.verifyTrue(contains(opts, """class"":""logical"""), opts);
        end

        function integerAndStructCapturesAreSkippedWithAReason(testCase)
            n = int32(3); s.k = 2; %#ok<NASGU>
            [~, ~, skipped] = phasecont.internal.importRequest( ...
                @(t, x) n*x(1) + s.k, 1, struct(), "x", "");
            testCase.verifyTrue(any(startsWith(skipped, "n")));
            testCase.verifyTrue(any(startsWith(skipped, "s")));
            fcn = @() phasecont.Model.fromFunction(@(t, x) n*x(1), ...
                Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:undeclared");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "int32"));
        end

        function aCapturedStructFieldIsUnsupportedAndNamesTheStruct(testCase)
            sx.k = 2; %#ok<STRNU>
            fcn = @() phasecont.Model.fromFunction(@(t, x) sx.k*x(1), ...
                Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "sx.k"), msg);
            testCase.verifyTrue(contains(msg, "sx (a struct"), msg);
        end

        function aCapturedMatrixIsNamedWithItsReason(testCase)
            Mx = [1 2; 3 4]; %#ok<NASGU>
            fcn = @() phasecont.Model.fromFunction(@(t, x) Mx(2, 2)*x(1), ...
                Init = 1, StateNames = "x");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:unsupported");
            msg = testCase.messageOf(fcn);
            testCase.verifyTrue(contains(msg, "Mx (a 2x2 matrix)"), msg);
        end

        function aHugeCapturedVectorIsRefusedBeforeItIsEncoded(testCase)
            limit = 8*2^20;
            % 0.5 takes 3 characters and a comma.
            under = 0.5*ones(floor(limit/4) - 100, 1); %#ok<NASGU>
            [~, opts] = phasecont.internal.importRequest( ...
                @(t, x) under(2)*x(1), 1, struct(), "x", "");
            testCase.verifyLessThanOrEqual(strlength(opts), limit);
            over = 0.5*ones(ceil(limit/4) + 100, 1); %#ok<NASGU>
            fcn = @() phasecont.internal.importRequest( ...
                @(t, x) over(2)*x(1), 1, struct(), "x", "");
            testCase.verifyEqual(testCase.idOf(fcn), "phasecont:import:tooLarge");
            testCase.verifyTrue(contains(testCase.messageOf(fcn), "captured variable over"));
            % Random numbers take about 20 characters each, and the call
            % answers in seconds and not after the engine has seen the text.
            big = rand(1e6, 1); %#ok<NASGU>
            tic;
            fcn = @() phasecont.Model.fromFunction(@(t, x) big(2)*x(1), ...
                Init = 1, StateNames = "x");
            id = testCase.idOf(fcn);
            testCase.verifyEqual(id, "phasecont:import:tooLarge");
            testCase.verifyLessThan(toc, 10);
        end

        function aLongVectorEncodesAsTheElementsOneByOne(testCase)
            rng(5);
            A = [rand(1, 40), 1e-310, -2^53, 1/3, 0.1 + 0.2]; %#ok<NASGU>
            [~, opts] = phasecont.internal.importRequest( ...
                @(t, x) A(2)*x(1), 1, struct(), "x", "");
            parts = arrayfun(@phasecont.internal.num2json, A);
            testCase.verifyTrue(contains(opts, "[" + join(parts, ",") + "]"));
        end
    end
end
