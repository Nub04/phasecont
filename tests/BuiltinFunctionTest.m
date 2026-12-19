classdef BuiltinFunctionTest < matlab.unittest.TestCase
    % The builtin functions of the model language against independent
    % references, on the three evaluators (JIT, fallback interpreter, AOT).
    %
    % Every model is "y1'=0, y2'=0, q'=<f>(y1,y2)" and the test reads q' with
    % Model.rhs at the 18 by 18 grid
    %   pts = [-3 -1.5 -1 -0.5 -0 0 0.3 1 2.5 10 750 -750 1e-300 5e-324 1e300 Inf -Inf NaN].
    % References are MATLAB built-ins (sin cos tan atan sinh cosh tanh exp erf
    % erfc sign floor ceil abs sqrt log log10 atan2 gammaln gamma besselj
    % bessely), plain division, the C99 rules for pow, an exact BigDecimal
    % remainder for mod (the XPPAUT rule in crates/pc-ode/docs/language.md:
    % r = fmod(x,y), plus y when r < 0) and the documented rule
    % min(x,y) = x < y ? x : y. No expected value comes from this engine.
    %
    % Where MATLAB is not finite the engine raises phasecont:engine:numeric,
    % because Model.rhs refuses a non-finite output.
    %
    % Known deviations, each pinned in its own test below and left out of the
    % grid check:
    %   mod      C fmod plus y, so mod(-1.5,0.3) is 0.3 - 1.1e-16 where MATLAB
    %            mod snaps a quotient within eps of an integer and gives 0.
    %   atan2    atan2(0,-0) = +pi and atan2(-0,-0) = -pi (C99 Annex F);
    %            MATLAB gives 0 for both.
    %   besselj, bessely at x = Inf with a finite order: the engine gives 0,
    %            the limit; MATLAB gives NaN.
    %   y*0      jit and aot fold it to +0 even for y = Inf or NaN, the
    %            fallback interpreter computes it and raises. Which one is
    %            right is an open owner item (OWNER-8), so it is not asserted
    %            either way. Only finite y is checked, and only with ==, since
    %            the sign of the zero differs by evaluator.
    % The three documented rows of language.md that fold (xx*0 at Inf and NaN,
    % xx-xx at Inf) are left out of the documented-value test for the same
    % reason.

    properties (Constant)
        Pts = [-3 -1.5 -1 -0.5 -0 0 0.3 1 2.5 10 750 -750 1e-300 5e-324 1e300 Inf -Inf NaN]
        Evals = ["jit" "fallback" "aot"]
        NumericId = "phasecont:engine:numeric"
    end

    properties
        Ref      % struct from reference()
        Store    % Store.(ev).(name) = struct(got, raised, ids); Store.(ev).Evaluator
        Doc      % struct from docCases()
        DocStore % DocStore.(ev) = struct(Finite, FiniteEvaluator, Raises)
        HaveAot (1,1) logical = false
    end

    methods (TestClassSetup)
        function setUp(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "tests")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue( ...
                isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.Ref = BuiltinFunctionTest.reference();
            testCase.Doc = BuiltinFunctionTest.docCases();
            testCase.HaveAot = ~isempty(mex.getCompilerConfigurations("C", "Installed")) ...
                && ~isempty(mex.getCompilerConfigurations("C", "Selected"));
            names = testCase.Ref.Names;
            half = ceil(numel(names) / 2);
            groups = {names(1:half), names(half+1:end)};
            testCase.Store = struct();
            testCase.DocStore = struct();
            for ev = ["jit" "fallback"]
                for g = 1:2
                    testCase.Store = BuiltinFunctionTest.gridStore(testCase.Store, ev, testCase.Ref, groups{g});
                end
                testCase.DocStore.(ev) = BuiltinFunctionTest.docStore(ev, testCase.Doc);
            end
            if testCase.HaveAot
                % The AOT compile budget is 120 s per batch. A slow runner
                % (macos-15-intel) used up a batch of half the functions, so
                % each function gets its own batch.
                for nm = names
                    clear aotCompileBudget
                    testCase.Store = BuiltinFunctionTest.gridStore(testCase.Store, "aot", testCase.Ref, nm);
                end
                clear aotCompileBudget
                testCase.DocStore.aot = BuiltinFunctionTest.docStore("aot", testCase.Doc);
                clear aotCompileBudget
            end
        end
    end

    methods (Test)
        function gridMatchesMatlabOnJit(testCase)
            testCase.checkGrid("jit");
        end

        function gridMatchesMatlabOnFallback(testCase)
            testCase.checkGrid("fallback");
        end

        function gridMatchesMatlabOnAot(testCase)
            testCase.assumeTrue(testCase.HaveAot, "no mex C compiler is selected");
            testCase.checkGrid("aot");
        end

        function jitAndFallbackAgreeBitForBit(testCase)
            % maxulp 0 and the same sign of every zero, for every column of
            % every function, including the pinned deviations (all
            % evaluators give the same bits there). y*0 is the one function
            % left out (see the header).
            testCase.checkSameBits("fallback");
        end

        function jitAndAotAgreeBitForBit(testCase)
            testCase.assumeTrue(testCase.HaveAot, "no mex C compiler is selected");
            testCase.checkSameBits("aot");
        end

        function documentedValuesOnJit(testCase)
            testCase.checkDoc("jit");
        end

        function documentedValuesOnFallback(testCase)
            testCase.checkDoc("fallback");
        end

        function documentedValuesOnAot(testCase)
            testCase.assumeTrue(testCase.HaveAot, "no mex C compiler is selected");
            testCase.checkDoc("aot");
        end

        function modFollowsTheXppRuleNotMatlabMod(testCase)
            % Deviation: mod is C fmod plus y (language.md). MATLAB mod treats
            % a quotient within eps of an integer as exact and returns 0 for
            % these two, the engine returns the exact fmod remainder plus y.
            cases = [-1.5 0.3; -3 0.3; -0.3 0.1];
            for ev = testCase.available()
                for k = 1:size(cases, 1)
                    x = cases(k, 1); y = cases(k, 2);
                    want = BuiltinFunctionTest.modRule(x, y);
                    got = testCase.evalQ(ev, "mod(y1,y2)", [x; y; 0]);
                    testCase.verifyEqual(got, want, sprintf("%s mod(%g,%g)", ev, x, y));
                    if k <= 2
                        testCase.verifyNotEqual(got, mod(x, y), ...
                            sprintf("%s mod(%g,%g) should differ from MATLAB mod", ev, x, y));
                        testCase.verifyEqual(mod(x, y), 0);
                    end
                end
            end
        end

        function atan2OfSignedZerosFollowsC99(testCase)
            % Deviation: C99 Annex F gives atan2(+0,-0) = +pi and
            % atan2(-0,-0) = -pi. MATLAB gives 0 for both.
            for ev = testCase.available()
                testCase.verifyEqual(testCase.evalQ(ev, "atan2(y1,y2)", [0; -0; 0]), pi, "AbsTol", 0, ...
                    sprintf("%s atan2(0,-0)", ev));
                testCase.verifyEqual(testCase.evalQ(ev, "atan2(y1,y2)", [-0; -0; 0]), -pi, "AbsTol", 0, ...
                    sprintf("%s atan2(-0,-0)", ev));
            end
            testCase.verifyEqual(atan2(0, -0), 0);
        end

        function besselAtInfiniteArgumentIsTheLimit(testCase)
            % Deviation: besselj(n,Inf) and bessely(n,Inf) are 0, the limit.
            % MATLAB gives NaN. A NaN argument raises.
            testCase.verifyTrue(isnan(besselj(1, Inf)));
            for ev = testCase.available()
                for fn = ["besselj(y2,y1)" "bessely(y2,y1)"]
                    testCase.verifyEqual(testCase.evalQ(ev, fn, [Inf; 1; 0]), 0, ...
                        sprintf("%s %s at Inf", ev, fn));
                    testCase.verifyError(@() testCase.evalQ(ev, fn, [NaN; 1; 0]), testCase.NumericId);
                end
            end
        end

        function productWithZeroIsZeroForFiniteFactors(testCase)
            % y*0 at Inf or NaN differs between the fallback and jit/aot
            % (OWNER-8): not asserted. Finite y gives zero on all three.
            ys = [-3 -1.5 -0.5 0 0.3 2.5 750 1e300 1e-300 5e-324];
            for ev = testCase.available()
                for y = ys
                    testCase.verifyTrue(testCase.evalQ(ev, "y1*0", [y; 0; 0]) == 0, ...
                        sprintf("%s %g*0", ev, y));
                end
            end
        end

        function minAndMaxAgreeWithMatlabAwayFromNaN(testCase)
            % The documented rule min = x < y ? x : y used as the reference
            % equals MATLAB min and max wherever neither argument is NaN.
            [A, B] = ndgrid(testCase.Pts(~isnan(testCase.Pts)));
            testCase.verifyEqual(testCase.Ref.min(~isnan(testCase.Ref.X(1,:)) & ~isnan(testCase.Ref.X(2,:))), min(A(:)', B(:)'));
            testCase.verifyEqual(testCase.Ref.max(~isnan(testCase.Ref.X(1,:)) & ~isnan(testCase.Ref.X(2,:))), max(A(:)', B(:)'));
        end
    end

    methods
        function evs = available(testCase)
            evs = ["jit" "fallback"];
            if testCase.HaveAot, evs(end+1) = "aot"; end
        end

        function checkGrid(testCase, ev)
            R = testCase.Ref;
            for nm = R.Names
                s = testCase.Store.(ev).(nm);
                testCase.verifyEqual(testCase.Store.(ev).Evaluator.(nm), ev, ...
                    sprintf("%s: the model did not run on %s", nm, ev));
                X = R.Cols.(nm);
                want = R.(nm);
                skip = R.Skip.(nm);
                raised = s.raised; got = s.got;
                testCase.verifyTrue(all(s.ids == testCase.NumericId), ...
                    sprintf("%s on %s raised with ids %s", nm, ev, strjoin(s.ids, ",")));
                finiteWant = isfinite(want);
                badRaise = raised & finiteWant & ~skip;
                silent = ~raised & ~finiteWant & ~skip;
                ok = ~raised & finiteWant & ~skip;
                tol = 1e-12 * max(abs(want), 1e-300);
                bad = ok & ~(got == want | abs(got - want) <= tol);
                testCase.verifyFalse(any(badRaise), BuiltinFunctionTest.where(nm, ev, "raised where MATLAB is finite", badRaise, X));
                testCase.verifyFalse(any(silent), BuiltinFunctionTest.where(nm, ev, "finite where MATLAB is not finite", silent, X));
                testCase.verifyFalse(any(bad), BuiltinFunctionTest.where(nm, ev, "differs from MATLAB by more than 1e-12 relative", bad, X));
            end
        end

        function checkSameBits(testCase, ev)
            for nm = testCase.Ref.Names
                a = testCase.Store.jit.(nm);
                b = testCase.Store.(ev).(nm);
                testCase.verifyEqual(b.raised, a.raised, ...
                    sprintf("%s: raised columns differ, jit vs %s", nm, ev));
                both = ~a.raised & ~b.raised;
                ba = typecast(a.got(both), "uint64");
                bb = typecast(b.got(both), "uint64");
                nbad = nnz(ba ~= bb);
                testCase.verifyEqual(nbad, 0, ...
                    sprintf("%s: %d columns differ in the last bit or in the sign of a zero, jit vs %s", nm, nbad, ev));
            end
        end

        function checkDoc(testCase, ev)
            D = testCase.Doc; S = testCase.DocStore.(ev);
            testCase.verifyEqual(S.FiniteEvaluator, ev);
            for k = 1:numel(D.FiniteIdx)
                c = D.FiniteIdx(k);
                testCase.verifyEqual(S.Finite(k), D.Want(c), "RelTol", D.Tol(c), "AbsTol", 0, ...
                    sprintf("%s: %s at xx=%g", ev, D.Expr(c), D.X(c)));
            end
            for k = 1:numel(D.RaiseIdx)
                c = D.RaiseIdx(k);
                testCase.verifyEqual(S.Raises(k), testCase.NumericId, ...
                    sprintf("%s: %s should raise as non-finite", ev, D.Expr(c)));
            end
        end

        function q = evalQ(testCase, ev, expr, x)
            m = BuiltinFunctionTest.build(ev, "y1'=0" + newline + "y2'=0" + newline + "q'=" + expr + newline ...
                + "init y1=0,y2=0,q=0" + newline);
            testCase.addTeardown(@() delete(m));
            F = m.rhs(x(:));
            q = F(3);
        end
    end

    methods (Static)
        function msg = where(nm, ev, what, mask, X)
            idx = find(mask);
            if isempty(idx), msg = ""; return, end
            k = idx(1);
            msg = sprintf("%s on %s: %d columns %s, first at (y1,y2)=(%g,%g)", ...
                nm, ev, numel(idx), what, X(1,k), X(2,k));
        end

        function m = build(ev, text)
            lastwarn("");
            evalc('m = phasecont.Model.fromSource(text, Evaluator=ev);');
            [wmsg, wid] = lastwarn;
            if ev == "aot" && wid == "phasecont:aot:compile"
                error("BuiltinFunctionTest:aotFellBack", ...
                    "the AOT compile fell back to the JIT: %s", wmsg);
            end
        end

        function store = gridStore(store, ev, R, names)
            for nm = names
                text = "y1'=0" + newline + "y2'=0" + newline + "q'=" + R.Expr.(nm) + newline ...
                    + "init y1=0,y2=0,q=0" + newline;
                m = BuiltinFunctionTest.build(ev, text);
                X = R.Cols.(nm);
                [F, raised, ids] = BuiltinFunctionTest.evalCols(m, X);
                store.(ev).(nm) = struct("got", F(3, :), "raised", raised, "ids", ids);
                store.(ev).Evaluator.(nm) = string(m.Evaluator);
                delete(m);
            end
        end

        function [F, raised, ids] = evalCols(m, X)
            raised = false(1, size(X, 2)); F = NaN(numel(m.Variables), size(X, 2)); ids = strings(0, 1);
            try
                F = m.rhs(X);
            catch
                for k = 1:size(X, 2)
                    try
                        F(:, k) = m.rhs(X(:, k));
                    catch err
                        raised(k) = true; ids(end+1, 1) = string(err.identifier); %#ok<AGROW>
                    end
                end
                ids = unique(ids);
            end
        end

        function R = reference()
            P = BuiltinFunctionTest.Pts;
            F1 = ["sin" "cos" "tan" "asin" "acos" "atan" "sinh" "cosh" "tanh" "exp" "ln" "log" "log10" ...
                "sqrt" "abs" "heav" "sign" "flr" "ceil" "erf" "erfc" "lgamma"];
            two = struct("atan2", "atan2(y1,y2)", "mod", "mod(y1,y2)", "min", "min(y1,y2)", ...
                "max", "max(y1,y2)", "pow", "y1^y2", "div", "y1/y2", ...
                "ifgt", "if(y1>y2)then(y1)else(y2)", "cmp", "(y1<y2)+2*(y1==y2)", ...
                "and", "y1&y2", "or", "y1|y2", "not", "not(y1)", "neg", "-y1");
            F2 = string(fieldnames(two))';
            R.Names = [F1 F2 "besselj" "bessely"];
            R.Expr = struct();
            for f = F1, R.Expr.(f) = f + "(y1)"; end
            for f = F2, R.Expr.(f) = two.(f); end
            R.Expr.besselj = "besselj(y2,y1)";
            R.Expr.bessely = "bessely(y2,y1)";
            [A, B] = ndgrid(P, P); X1 = [A(:)'; B(:)'; zeros(1, numel(A))];
            ords = [-3 -2.5 0 1 1.5 2 5 10 NaN]; xs = [-5 -1 -0.5 0 0.3 1 2.5 10 750 Inf NaN];
            [A2, B2] = ndgrid(xs, ords); X2 = [A2(:)'; B2(:)'; zeros(1, numel(A2))];
            R.X = X1;
            y1 = X1(1,:); y2 = X1(2,:);
            R.sin = sin(y1); R.cos = cos(y1); R.tan = tan(y1); R.atan = atan(y1);
            R.asin = NaN(size(y1)); R.acos = NaN(size(y1)); in = abs(y1) <= 1;
            R.asin(in) = asin(y1(in)); R.acos(in) = acos(y1(in));
            R.sinh = sinh(y1); R.cosh = cosh(y1); R.tanh = tanh(y1); R.exp = exp(y1);
            lg = NaN(size(y1)); pos = y1 > 0; lg(pos) = log(y1(pos)); lg(y1 == 0) = -Inf;
            R.ln = lg; R.log = lg;
            l10 = NaN(size(y1)); l10(pos) = log10(y1(pos)); l10(y1 == 0) = -Inf; R.log10 = l10;
            sq = NaN(size(y1)); nn = y1 >= 0; sq(nn) = sqrt(y1(nn)); R.sqrt = sq;
            R.abs = abs(y1); R.heav = double(y1 >= 0); R.sign = sign(y1);
            R.flr = floor(y1); R.ceil = ceil(y1); R.erf = erf(y1); R.erfc = erfc(y1);
            % ln|Gamma(x)|: gammaln for x > 0 (gamma overflows past 171.6 and
            % underflows to Inf below 1e-308), log|gamma| for x < 0, poles
            % (0 and the negative integers) and +-Inf give +Inf.
            lgm = NaN(size(y1));
            p = y1 > 0 & isfinite(y1); lgm(p) = gammaln(y1(p));
            n = y1 < 0 & isfinite(y1) & y1 ~= floor(y1); lgm(n) = log(abs(gamma(y1(n))));
            lgm(y1 == 0 | isinf(y1) | (y1 < 0 & y1 == floor(y1))) = Inf;
            R.lgamma = lgm;
            R.atan2 = atan2(y1, y2);
            R.mod = arrayfun(@BuiltinFunctionTest.modRule, y1, y2);
            lt = y1 < y2; mn = y2; mn(lt) = y1(lt); R.min = mn;
            gt = y1 > y2; mx = y2; mx(gt) = y1(gt); R.max = mx;
            R.pow = arrayfun(@BuiltinFunctionTest.powC99, y1, y2);
            R.div = y1 ./ y2;
            ig = y2; ig(gt) = y1(gt); R.ifgt = ig;
            R.cmp = double(y1 < y2) + 2*double(y1 == y2);
            R.and = double((y1 ~= 0) & (y2 ~= 0)); R.or = double((y1 ~= 0) | (y2 ~= 0));
            R.not = double(y1 == 0); R.neg = -y1;
            yb = X2(1,:); nb = fix(X2(2,:));
            bj = NaN(size(yb)); by = NaN(size(yb));
            for k = 1:numel(yb)
                if isfinite(nb(k)) && isfinite(yb(k))
                    v = besselj(nb(k), yb(k)); if isreal(v), bj(k) = v; end
                    if yb(k) > 0
                        v = bessely(nb(k), yb(k)); if isreal(v), by(k) = v; end
                    elseif yb(k) == 0
                        by(k) = -Inf;
                    end
                end
            end
            R.besselj = bj; R.bessely = by;
            R.Cols = struct();
            R.Skip = struct();
            for nm = R.Names
                R.Cols.(nm) = X1;
                R.Skip.(nm) = false(1, size(X1, 2));
            end
            for nm = ["besselj" "bessely"]
                R.Cols.(nm) = X2;
                % Pinned: x = Inf with a finite order gives 0, not NaN.
                R.Skip.(nm) = X2(1,:) == Inf & isfinite(X2(2,:));
            end
            % Pinned: atan2 of a zero with -0 (see atan2OfSignedZerosFollowsC99).
            R.Skip.atan2 = y1 == 0 & y2 == 0 & 1 ./ y2 < 0;
        end

        function r = modRule(x, y)
            % XPPAUT 8.0 mod: r = fmod(x,y), plus y when r < 0. The fmod
            % remainder is exact, so BigDecimal.remainder gives it exactly.
            if isnan(x) || isnan(y) || isinf(x) || y == 0
                r = NaN; return
            end
            if isinf(y)
                c = x;
            else
                c = java.math.BigDecimal(x).remainder(java.math.BigDecimal(y)).doubleValue();
            end
            if c < 0, c = c + y; end
            r = c;
        end

        function r = powC99(a, b)
            % C99 Annex F pow for the real results MATLAB gives, plus the
            % special cases where MATLAB returns NaN or a complex number.
            if b == 0 || a == 1, r = 1; return, end
            if isnan(a) || isnan(b), r = NaN; return, end
            if a == -1 && isinf(b), r = 1; return, end
            v = a ^ b;
            if isreal(v), r = v; else, r = NaN; end
        end

        function D = docCases()
            % Measured values quoted in crates/pc-ode/docs/language.md, one
            % row per case: expression, xx, documented value, relative
            % tolerance (1e-7 for values printed with 8 digits, else 1e-12).
            % Left out: xx*0 at Inf and NaN and xx-xx at Inf (folding, OWNER-8).
            C = { ...
             'tan(1)', 0, 1.5574077, 1e-7; 'asin(1)', 0, 1.5707964, 1e-7; 'atan2(1,0)', 0, 1.5707964, 1e-7; ...
             'atan2(-1,-1)', 0, -2.3561945, 1e-7; 'exp(710)', 0, Inf, 0; 'log(100)', 0, 4.6051702, 1e-7; ...
             'ln(100)', 0, 4.6051702, 1e-7; 'log10(100)', 0, 2, 1e-12; 'log(-1)', 0, NaN, 0; 'sqrt(-1)', 0, NaN, 0; ...
             'heav(0)', 0, 1, 1e-12; 'heav(-0)', 0, 1, 1e-12; 'sign(0)', 0, 0, 1e-12; 'sign(-3)', 0, -1, 1e-12; ...
             'mod(-7,3)', 0, 2, 1e-12; 'mod(7,-3)', 0, 1, 1e-12; 'mod(-7,-3)', 0, -4, 1e-12; 'mod(-7.5,2)', 0, 0.5, 1e-12; ...
             'mod(1,0)', 0, NaN, 0; 'mod(-0.1,1)', 0, 0.9, 1e-12; 'mod(2.5,-1)', 0, 0.5, 1e-12; ...
             'mod(-2.5,-1)', 0, -1.5, 1e-12; 'mod(-123456.75,7)', 0, 2.25, 1e-12; 'mod(0.75,-1)', 0, 0.75, 1e-12; ...
             'flr(-2.5)', 0, -3, 1e-12; 'flr(-2)', 0, -2, 1e-12; 'erf(1)', 0, 0.84270078, 1e-7; ...
             'lgamma(5)', 0, 3.1780539, 1e-7; 'lgamma(-0.5)', 0, 1.2655121, 1e-7; ...
             'besselj(1.5,1)-besselj(1,1)', 0, 0, 0; 'besselj(-0.5,1)-besselj(0,1)', 0, 0, 0; 'besselj(10001,1)', 0, NaN, 0; ...
             '0^0', 0, 1, 1e-12; '(-2)^3', 0, -8, 1e-12; '(-8)^(1/3)', 0, NaN, 0; '1/0', 0, Inf, 0; '0/0', 0, NaN, 0; ...
             'if(-1)then(5)else(7)', 0, 5, 1e-12; 'if(0)then(5)else(7)', 0, 7, 1e-12; '0.5&1', 0, 1, 1e-12; ...
             '(-0.5)&1', 0, 1, 1e-12; '3>2', 0, 1, 1e-12; '2>3', 0, 0, 1e-12; '2==2', 0, 1, 1e-12; ...
             'min(xx,1)', NaN, 1, 1e-12; 'max(xx,1)', NaN, 1, 1e-12; 'if(xx)then(5)else(7)', NaN, 5, 1e-12; ...
             'xx/xx', 0, NaN, 0; 'xx^0', NaN, 1, 1e-12; 'xx*1', NaN, NaN, 0; 'abs(xx)', -0, 0, 1e-12; ...
             'ceil(xx)', 2.1, 3, 1e-12; 'sqrt(xx)', -0, 0, 1e-12; ...
             'tb(1.5)', 0, 2.5, 1e-12; 'tb(-1)', 0, -1, 1e-12; 'tb(10)', 0, 28, 1e-12; 'tb(0)', 0, 0, 1e-12; 'tb(2)', 0, 4, 1e-12};
            D.Expr = string(C(:,1)); D.X = cell2mat(C(:,2)); D.Want = cell2mat(C(:,3)); D.Tol = cell2mat(C(:,4));
            D.RaiseIdx = find(~isfinite(D.Want))';
            D.FiniteIdx = find(isfinite(D.Want))';
        end

        function S = docStore(ev, D)
            % One model for every finite row (state xx_k feeds row k), one
            % model per row that is documented as non-finite.
            head = "table tb % 3 0 2 t^2" + newline;
            n = numel(D.FiniteIdx);
            lines = strings(1, 0);
            for k = 1:n
                c = D.FiniteIdx(k);
                e = regexprep(D.Expr(c), "\<xx\>", "xx" + k);
                lines(end+1) = "xx" + k + "'=0"; %#ok<AGROW>
                lines(end+1) = "d" + k + "'=" + e; %#ok<AGROW>
            end
            init = "init " + strjoin(arrayfun(@(k) "xx" + k + "=0,d" + k + "=0", 1:n), ",");
            m = BuiltinFunctionTest.build(ev, head + strjoin(lines, newline) + newline + init + newline);
            S.FiniteEvaluator = string(m.Evaluator);
            x = zeros(2*n, 1); x(1:2:end) = D.X(D.FiniteIdx);
            F = m.rhs(x);
            S.Finite = F(2:2:end)';
            delete(m);
            S.Raises = strings(1, numel(D.RaiseIdx));
            for k = 1:numel(D.RaiseIdx)
                c = D.RaiseIdx(k);
                e = regexprep(D.Expr(c), "\<xx\>", "xx");
                text = head + "xx'=0" + newline + "d'=" + e + newline + "init xx=0,d=0" + newline;
                m = BuiltinFunctionTest.build(ev, text);
                try
                    m.rhs([D.X(c); 0]);
                    S.Raises(k) = "no error";
                catch err
                    S.Raises(k) = string(err.identifier);
                end
                delete(m);
            end
        end
    end
end
