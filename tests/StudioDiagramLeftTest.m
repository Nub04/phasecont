classdef StudioDiagramLeftTest < matlab.unittest.TestCase
    % Picks that start nothing, branch points of a line of equilibria, switches
    % in small and large units, tall cycles and the line styles of the SPEC.
    % The windows are hidden.

    properties (Constant)
        % One parameter, a fold at a = 0.
        Fold = "par a=1" + newline + "x'=a-x^2" + newline + "y'=-y" + newline ...
            + "init x=1,y=0" + newline + "done" + newline
        % One parameter and one variable: a BP and an LP at r = 0.
        Fork = "par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0.5" ...
            + newline + "done" + newline
        % One parameter: folds at a = 0 and Hopf points at a = 1.
        FoldAndHopf = "par a=2" + newline + "x'=a-x^2" + newline ...
            + "u'=(a-1)*u-v-u*(u^2+v^2)" + newline + "v'=u+(a-1)*v-v*(u^2+v^2)" + newline ...
            + "init x=1.4,u=0,v=0" + newline + "done" + newline
        % At a = 0 every point of the line y = 0 rests.
        PredPrey = "par a=1, b=1" + newline + "x'=a*x-x*y" + newline + "y'=-y+b*x*y" ...
            + newline + "init x=1,y=0.5" + newline + "done" + newline
        % At r = 0 every point rests; its branch has marks of its own.
        Line = "par r=-1" + newline + "x'=r*x-x^2*r" + newline + "init x=0.3" ...
            + newline + "done" + newline
        % The point at r = 0 is too flat to be located.
        Flat = "par r=-1" + newline + "x'=x*(r-x)^3" + newline + "init x=0.3" ...
            + newline + "done" + newline
        % Every cycle stands at mu = 0, at every size.
        Rayleigh = "par mu=1" + newline + "x'=y" + newline + "y'=mu*(y-y^3/3)-x" ...
            + newline + "init x=0.5,y=0" + newline + "done" + newline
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

    methods
        function st = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off", Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function range(testCase, st, lo, hi)
            names = ["pc-slider-from-1" "pc-slider-to-1"];
            values = [lo hi];
            order = [2 1];
            if values(2) < testCase.one(st, names(1)).Value
                order = [1 2];
            end
            for k = order
                f = testCase.one(st, names(k));
                f.Value = values(k);
                f.ValueChangedFcn(f, struct());
            end
        end

        function press(testCase, st)
            b = testCase.one(st, "pc-slider-diagram-1");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function start(testCase, st)
            b = testCase.one(st, "pc-run-start");
            b.ButtonPushedFcn(b, struct());
            testCase.assertTrue(st.Runner.waitRun(120));
        end

        function at = special(testCase, r, label)
            % [branch, point] of the last special point with this label.
            at = [];
            for k = 1:numel(r.Branches)
                j = find(string({r.Branches{k}.Specials.Label}) == label, 1);
                if ~isempty(j)
                    at = [k j];
                end
            end
            testCase.assertNotEmpty(at, label);
        end

        function br = switched(testCase, st)
            % The branches that leave the line x = 0.
            br = st.Runner.Branches(cellfun(@(b) any(abs(b.U(:, 1)) > 0), st.Runner.Branches));
            testCase.assertNotEmpty(br, st.Status);
        end
    end

    methods (Test)
        function startAfterAnLpPickOfOneParameterRefuses(testCase)
            st = testCase.open(testCase.Fold);
            testCase.press(st);
            r = st.Runner;
            n = numel(r.Branches);
            at = testCase.special(r, "LP");
            r.pickSpecial(at(1), at(2));
            testCase.verifySubstring(st.Status, "no run starts from it");
            testCase.verifyFalse(contains(st.Status, "picked before"), st.Status);
            testCase.verifyEmpty(r.Seed);
            testCase.start(st);
            testCase.verifyNumElements(r.Branches, n, st.Status);
            testCase.verifyEqual(st.Status, "No run starts from the LP point, as an LP curve " ...
                + "needs two parameters and this model has one: click a point on a branch " ...
                + "instead, then press Start.");
            % A second Start says the same, and a point of a branch starts.
            testCase.start(st);
            testCase.verifySubstring(st.Status, "No run starts from the LP point");
            r.pickPoint(1, 3);
            testCase.start(st);
            testCase.verifyGreaterThan(numel(r.Branches), n, st.Status);
        end

        function theClickOnAJoinedMarkDoesNotOfferTheFold(testCase)
            st = testCase.open(testCase.Fork);
            testCase.press(st);
            r = st.Runner;
            hit = r.clickDiagram(0, 0);
            testCase.assertEqual(string(hit.Label), "BP", st.Status);
            testCase.verifyFalse(contains(st.Status, "click again"), st.Status);
            hit = r.clickDiagram(0, 0);
            testCase.assertEqual(string(hit.Label), "LP", st.Status);
            % The BP at the place does start a run.
            testCase.verifySubstring(st.Status, "click again");
            n = numel(r.Branches);
            testCase.start(st);
            testCase.verifyNumElements(r.Branches, n, st.Status);
            testCase.verifySubstring(st.Status, "No run starts from the LP point");
            r.clickDiagram(0, 0);
            testCase.start(st);
            testCase.verifyGreaterThan(numel(r.Branches), n, st.Status);
        end

        function theHopfPointOfSuchAModelStillStartsCycles(testCase)
            st = testCase.open(testCase.FoldAndHopf);
            testCase.press(st);
            r = st.Runner;
            at = testCase.special(r, "LP");
            r.pickSpecial(at(1), at(2));
            at = testCase.special(r, "H");
            r.pickSpecial(at(1), at(2));
            r.setSteps(5);
            testCase.start(st);
            testCase.verifyEqual(r.Branches{end}.Type, "LC", st.Status);
        end

        function aLineOfEquilibriaHasNoFailedSwitch(testCase)
            for text = [testCase.PredPrey, testCase.Line]
                st = testCase.open(text);
                testCase.press(st);
                testCase.verifySubstring(st.Status, "is a line of equilibria");
                testCase.verifySubstring(st.Status, "Diagram starts nothing more from it.");
                % The window 1100 pixels wide cuts the line after about 190.
                testCase.verifyLessThan(strfind(st.Status, "starts nothing"), 180);
                testCase.verifyFalse(contains(st.Status, "singular matrix"), st.Status);
                testCase.verifyFalse(contains(st.Status, "A run failed"), st.Status);
            end
        end

        function aFailedSwitchIsOneShortSentence(testCase)
            st = testCase.open(testCase.Flat);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "A run failed, the branch from the branch point at r = ");
            testCase.verifySubstring(st.Status, ": the point was not located well enough " ...
                + "(hold the pointer on this line for more).");
            testCase.verifyFalse(contains(st.Status, "switching needs"), st.Status);
            line = findall(st.Figure, "Tag", "pc-status");
            testCase.verifySubstring(string(line.Tooltip), ...
                "bad problem: the BP is not refined; switching needs the refined point");
            testCase.verifySubstring(string(line.Tooltip), st.Status);
        end

        function aReasonThatManyRunsShareIsSaidOnce(testCase)
            % At r = 0 every state rests: of the 25 starts of the window, 19
            % of those that are followed fail with the same words.
            st = testCase.open("par r=0" + newline + "x'=r*x*(x-r-0.5)" + newline ...
                + "init x=0.3" + newline + "done" + newline);
            testCase.range(st, -2, 2);
            testCase.press(st);
            testCase.verifySubstring(st.Status, ...
                "A run failed, equilibrium 2 of 25 and 18 more: singular matrix");
            testCase.verifyEqual(numel(strfind(st.Status, "the Jacobian is singular")), 1, st.Status);
        end

        function aSwitchInSmallUnitsOfTheParameterIsFollowed(testCase)
            for unit = [1e9 1e6 1e-6]
                st = testCase.open(sprintf("par r=%g\nx'=r*%g*x-x^3\ninit x=0.3\ndone\n", -1/unit, unit));
                testCase.range(st, -2/unit, 1/unit);
                testCase.press(st);
                testCase.verifyFalse(contains(st.Status, "could not be followed"), st.Status);
                br = testCase.switched(st);
                ends = cellfun(@(b) b.U(end, 1), br);
                % The end at the bound is located to the absolute tolerance of the
                % engine, which in units of 1e-9 is a part of the range.
                testCase.verifyEqual(sort(ends(:)).', [-1 1], AbsTol = 1e-3);
            end
        end

        function theWayBackOfAFallingBranchInSmallUnitsGoesBack(testCase)
            % x = -1e9 r leaves x = 0: its state falls as the parameter rises,
            % and only one equilibrium lies in the window.
            st = testCase.open("par r=-1e-9" + newline + "x'=r*1e9*x+x^2" + newline ...
                + "init x=0.1" + newline + "@ xlo=-0.5,xhi=0.5" + newline + "done" + newline);
            testCase.range(st, -2e-9, 1e-9);
            testCase.press(st);
            br = testCase.switched(st);
            % From x = -1 at r = 1e-9 to x = 2 at r = -2e-9.
            testCase.verifyEqual(min(cellfun(@(b) min(b.U(:, 1)), br)), -1, AbsTol = 1e-3);
            testCase.verifyEqual(max(cellfun(@(b) max(b.U(:, 1)), br)), 2, AbsTol = 1e-3);
        end

        function aWayBackThatTurnsOffRunsAgainFromTheFarEnd(testCase)
            % x = r + 0.5 leaves x = 0 at r = -0.5. The run back from the
            % first rows of that branch turns onto x = 0 again.
            st = testCase.open("par r=0" + newline + "x'=r*x*(x-r-0.5)" + newline ...
                + "init x=0.3" + newline + "done" + newline);
            testCase.range(st, -2, 2);
            testCase.press(st);
            br = testCase.switched(st);
            top = cellfun(@(b) max(b.U(b.Alpha > 1.9, 1), [], 1), br, "UniformOutput", false);
            testCase.verifyTrue(any(abs([top{:}] - 2.5) < 1e-3), st.Status);
        end

        function aRunBackOntoADrawnBranchIsDroppedAndSaid(testCase)
            % With states near 1e-6 the run back ends on x = 0, which is drawn.
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3*1e12" + newline ...
                + "init x=3e-7" + newline + "@ xlo=-2e-6,xhi=2e-6" + newline + "done" + newline);
            testCase.range(st, -2, 1);
            testCase.press(st);
            testCase.verifyNumElements(st.Runner.Branches, 3, st.Status);
            testCase.verifySubstring(st.Status, "The run back from 1 branch point turned onto " ...
                + "a drawn branch, so one side of the new branch may be missing.");
        end

        function aClosedNewBranchIsNotSaidToMissASide(testCase)
            % The branch from each branch point goes once round the circle,
            % so the run back lies on it and nothing is missing.
            st = testCase.open("par r=-1.5" + newline + "x'=x*(x^2+r^2-1)" + newline ...
                + "init x=0.1" + newline + "done" + newline);
            testCase.range(st, -2, 2);
            testCase.press(st);
            testCase.verifySubstring(st.Status, "1 branch is a closed loop and is complete.");
            testCase.verifyFalse(contains(st.Status, "may be missing"), st.Status);
            testCase.verifyNumElements(st.Runner.Branches, 3, st.Status);
        end

        function aSwitchWithSmallStatesDrawsOneSideAndWarns(testCase)
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3*1e18" + newline ...
                + "init x=3e-10" + newline + "@ xlo=-2e-9,xhi=2e-9" + newline + "done" + newline);
            testCase.range(st, -2, 1);
            testCase.press(st);
            testCase.verifyFalse(contains(st.Status, "drawn already"), st.Status);
            % One side is drawn. The engine's smallest step is larger than these
            % states, so its warning stands and the other side is not found.
            br = testCase.switched(st);
            testCase.verifyEqual(br{1}.U(end, 1), 1e-9, RelTol = 1e-6);
            testCase.verifySubstring(st.Status, "Hmin");
            testCase.verifyTrue(all(cellfun(@(b) size(b.U, 1) > 1, st.Runner.Branches)), st.Status);
        end

        function aSwitchWithLargeStatesIsDrawnOnBothSides(testCase)
            st = testCase.open("par r=-1" + newline + "x'=r*x-x^3*1e-12" + newline ...
                + "init x=3e5" + newline + "@ xlo=-2e6,xhi=2e6" + newline + "done" + newline);
            testCase.range(st, -2, 1);
            testCase.press(st);
            testCase.verifyFalse(contains(st.Status, "step limit"), st.Status);
            br = testCase.switched(st);
            testCase.verifyEqual(br{1}.Alpha(end), 1, AbsTol = 1e-6);
            testCase.verifyEqual(br{1}.U(end, 1), 1e6, RelTol = 1e-6);
            % The way back goes through the branch point to the other side.
            low = cellfun(@(b) min(b.U(:, 1)), br);
            testCase.verifyEqual(min(low), -1e6, RelTol = 1e-6);
        end

        function tallCyclesDoNotFlattenTheDiagram(testCase)
            st = testCase.open(testCase.Rayleigh);
            testCase.press(st);
            r = st.Runner;
            at = testCase.special(r, "H");
            r.pickSpecial(at(1), at(2));
            testCase.start(st);
            br = r.Branches{end};
            testCase.assertEqual(br.Type, "LC");
            top = max(br.U(:));
            testCase.assertGreaterThan(top, 50);
            testCase.verifyTrue(startsWith(st.Status, "mu stayed at 0 along the whole branch " ...
                + "(double click the diagram to see all of it):"), st.Status);
            ax = testCase.one(st, "pc-diagram-special");
            ax = ancestor(ax(1), "axes");
            testCase.verifyLessThan(ax.YLim(2), 10);
            testCase.verifyGreaterThan(ax.YLim(1), -10);
            % Every point is drawn, and a double click shows it.
            lines = findobj(ax, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            testCase.verifyGreaterThan(max([lines.YData]), 50);
            st.Figure.SelectionType = 'open';
            ax.ButtonDownFcn(ax, struct("IntersectionPoint", [0 0 0]));
            testCase.verifyGreaterThan(ax.YLim(2), 0.9 * top);
        end

        function theSpecNamesTheLineStylesOfTheKey(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            lines = readlines(fullfile(root, "docs", "SPEC.md"));
            said = lines(startsWith(lines, "- Diagram. The finished branches"));
            testCase.assertNumElements(said, 1);
            testCase.verifySubstring(said, "drawn with solid stable and dashed not stable runs");
        end
    end
end
