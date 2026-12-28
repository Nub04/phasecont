classdef StudioRunDecisionsTest < matlab.unittest.TestCase
    % The Run tab, the diagram and the LaTeX tab as the owner decided on
    % 2026-12-23: the Diagram button, the Run settings of a session, the
    % marks and the key of the diagram, warnings, clicks, questions before
    % something is lost and delay runs. The windows are hidden unless a test
    % is about a question, which only a shown window asks.

    properties (Constant)
        % A Hopf point at mu = 0.
        Hopf = "par mu=-0.5" + newline + "x'=mu*x-y-x*(x^2+y^2)" + newline + ...
            "y'=x+mu*y-y*(x^2+y^2)" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % Two delay states with a Hopf point at a = pi/2.
        Wright = "par a=1, tau=1" + newline + "x'=-a*delay(x,tau)" + newline + ...
            "y'=-y" + newline + "init x=0.1,y=0" + newline + "done" + newline
        % An LP point at b1 = 0 and a Hopf point at b1 = -0.25 for b2 = 0.5.
        Bt = "par b1=-1,b2=0.5" + newline + "x'=y" + newline + ...
            "y'=b1+b2*y+x^2+x*y" + newline + "init x=-1,y=0" + newline + "done" + newline
        % A period doubling at r = 3.
        Logistic = "par r=2.5" + newline + "x(t+1)=r*x*(1-x)" + newline + ...
            "init x=0.6" + newline + "done" + newline
        % Side branches x = +-sqrt(r) from the branch point at r = 0.
        Pitchfork = "par r=-1" + newline + "x'=r*x-x^3" + newline + "init x=0" + ...
            newline + "done" + newline
        Eight = "par a=1,b=1,c=1,d=1,e=1,f=1,g=1,h=1" + newline + ...
            "x'=a+b+c+d-x" + newline + "y'=e+f+g+h-y" + newline + "done" + newline
        VdP = "par mu=1" + newline + "x'=y" + newline + "y'=mu*(1-x^2)*y-x" + ...
            newline + "init x=0.5,y=0" + newline + "done" + newline
        % FitzHugh-Nagumo: its cycles need a fine mesh.
        FHN = "par I=0" + newline + "x'=x-x^3/3-y+I" + newline + ...
            "y'=0.08*(x+0.7-0.8*y)" + newline + "init x=-1.2,y=-0.62" + ...
            newline + "done" + newline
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
        function st = open(testCase, text, visible)
            if nargin < 3
                visible = "off";
            end
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = visible, Model = m);
            testCase.addTeardown(@() delete(st));
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function press(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function runNow(testCase, st)
            st.Runner.start();
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function diagram(testCase, st)
            testCase.press(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Runner.waitRun(90));
        end

        function [b, j] = special(testCase, r, label)
            for b = 1:numel(r.Branches)
                j = find(string({r.Branches{b}.Specials.Label}) == label, 1);
                if ~isempty(j)
                    return
                end
            end
            testCase.assertFail("no " + label + " point");
        end

        function v = option(~, args, name)
            v = [];
            for k = 3:2:numel(args)
                if strcmpi(string(args{k}), name)
                    v = args{k+1};
                end
            end
        end

        function st = hopfDiagram(testCase, visible)
            if nargin < 2
                visible = "off";
            end
            st = testCase.open(testCase.Hopf, visible);
            testCase.diagram(st);
            testCase.assertNumElements(st.Runner.Branches, 2);
        end

        function st = delayBranch(testCase)
            st = testCase.open(testCase.Wright);
            r = st.Runner;
            r.setState([0 0]);
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(20, -1);
            testCase.runNow(st);
        end

        function resize(~, st, w, h)
            p = st.Figure.Position;
            st.Figure.Position = [p(1) p(2) w h];
            st.applyLayout();
        end

        function st = document(testCase, visible)
            st = testCase.open(testCase.Hopf, visible);
            st.show("LaTeX");
        end
    end

    methods (Test)
        % ---- the Diagram button ----

        function diagramTakes5000StepsWhenStepsIsEmpty(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            testCase.verifyEqual(testCase.option(r.BranchCalls{1}, "MaxSteps"), 5000);
            testCase.verifyEqual(testCase.option(r.BranchCalls{2}, "MaxSteps"), 5000);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-steps").Value), "");
            testCase.verifySubstring(string(testCase.one(st, "pc-run-steps").Tooltip), "5000");
            r.setSteps(7);
            testCase.diagram(st);
            testCase.verifyEqual(testCase.option(r.BranchCalls{end}, "MaxSteps"), 7);
        end

        function aSecondPressReplacesTheBranchesOfTheLast(testCase)
            st = testCase.hopfDiagram();
            testCase.verifyFalse(contains(st.Status, "Replaced"), st.Status);
            testCase.diagram(st);
            testCase.verifyNumElements(st.Runner.Branches, 2);
            testCase.verifySubstring(st.Status, "Replaced the 2 branches of the last Diagram press.");
        end

        function branchesThatARunStartedFromStay(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            r.setSteps(20);
            testCase.runNow(st);
            r.setSteps([]);
            testCase.assertNumElements(r.Branches, 3);
            testCase.diagram(st);
            testCase.verifyNumElements(r.Branches, 5);
        end

        function savedBranchesStay(testCase)
            st = testCase.hopfDiagram();
            file = string(tempname) + ".pcsession.json";
            testCase.addTeardown(@() delete(file));
            st.saveSession(file);
            testCase.diagram(st);
            testCase.verifyNumElements(st.Runner.Branches, 4);
        end

        % ---- the Run settings of a session ----

        function theRunSettingsAreTheBoxesThatDiffer(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            testCase.verifyEmpty(fieldnames(r.fieldsToSave()));
            r.setBounds([-1 2]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            s = r.fieldsToSave();
            testCase.verifyEqual(s, struct("From", '-1', "To", '2', "Steps", '400', ...
                "More", 'Hmax = 2, H0 = 0.5'));
            other = testCase.open(testCase.Hopf);
            note = other.Runner.loadFields(jsondecode(jsonencode(s)));
            testCase.verifyEqual(note, "");
            testCase.verifyEqual(other.Runner.fieldsToSave(), s);
            testCase.verifyEqual(other.Runner.loadFields(struct()), "");
            testCase.verifyEmpty(fieldnames(other.Runner.fieldsToSave()));
            testCase.verifyNotEqual(other.Runner.loadFields(struct("From", 3)), "");
            testCase.verifyEmpty(fieldnames(other.Runner.fieldsToSave()));
        end

        function theRootsOfADelayRunAreKept(testCase)
            st = testCase.open(testCase.Wright);
            st.Runner.setRoots(20, -1);
            testCase.verifyEqual(st.Runner.fieldsToSave(), struct("RootsN", '20', "ReMin", '-1'));
        end

        % ---- the diagram ----

        function theSolidPartEndsAtTheHopfMark(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            [b, j] = testCase.special(r, "H");
            at = r.Branches{b}.Specials(j).P(1);
            solid = findobj(st.Figure, "Tag", "pc-diagram-stable");
            testCase.verifyEqual(max([solid.XData]), at, AbsTol = 0);
            dashed = findobj(st.Figure, "Tag", "pc-diagram-unstable");
            testCase.verifyEqual(min([dashed.XData]), at, AbsTol = 0);
            br = r.Branches{b};
            k = 3;
            hit = r.clickDiagram(br.Alpha(k), br.U(k, 1));
            testCase.verifyEqual(br.Alpha(hit.Index), br.Alpha(k));
        end

        function theHalvesOfOnePressShareAColorAndAKeyExplains(testCase)
            st = testCase.open(testCase.Hopf);
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-diagram-key", "Visible", "on"));
            testCase.diagram(st);
            lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            colors = unique(vertcat(lines.Color), "rows");
            testCase.verifySize(colors, [1 3]);
            key = testCase.one(st, "pc-diagram-key");
            testCase.verifyEqual(string(key.Text), "solid stable, dashed not stable, pink: mu now");
            testCase.press(st, "pc-diagram-clear");
            testCase.verifyEqual(string(key.Text), "");
        end

        function theCyclesOfADelayModelAreDotted(testCase)
            st = testCase.delayBranch();
            r = st.Runner;
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            r.setType("LC");
            r.setBounds([0 3]);
            r.setMesh(10, 3);
            r.setSteps(5);
            r.setMore("Eps = 0.05, Floquet = struct(NHist = 12, Count = 4)");
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            testCase.verifySize(r.Branches{2}.Eigenvalues, [size(r.Branches{2}.Alpha, 1) 4]);
            lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$", ...
                "LineStyle", ":");
            testCase.verifyNumElements(lines, 2);
            testCase.verifyEqual(unique(string({lines.Tag})), "pc-diagram-unstable");
            testCase.verifySubstring(string(testCase.one(st, "pc-diagram-key").Text), ...
                "solid stable, dashed not stable, dotted: stability not computed");
            txt = st.scriptText();
            testCase.verifySubstring(txt, "struct(""NHist"", 12, ""Count"", 4)");
        end

        function floquetNeedsBothItsNumbers(testCase)
            g = @phasecont.app.RunPanel.parseMore;
            testCase.verifyEqual(g("Floquet = struct(NHist = 12, Count = 4), Eps = 0.1"), ...
                {'Floquet', struct("NHist", 12, "Count", 4), 'Eps', 0.1});
            for text = ["Floquet = struct(NHist = 12)" "Floquet = struct(Count = 4)" ...
                    "Floquet = struct(NHist = 12, Count = x)" "Floquet = 4"]
                testCase.verifyError(@() g(text), "phasecont:app:badOption", text);
            end
        end

        function foldAndHopfCurvesDifferAndAreNamed(testCase)
            st = testCase.open(testCase.Bt);
            r = st.Runner;
            r.setState([-1 0]);
            r.setFree("b1");
            r.setBounds([-1 1]);
            testCase.runNow(st);
            for label = ["LP" "H"]
                [b, j] = testCase.special(r, label);
                r.pickSpecial(b, j);
                r.setType(label);
                r.setFree2("b2");
                r.setBounds([0 1]);
                r.setSteps(30);
                testCase.runNow(st);
            end
            curves = findobj(st.Figure, "Tag", "pc-diagram-curve");
            testCase.assertNumElements(curves, 2);
            testCase.verifyNotEqual(string(curves(1).LineStyle), string(curves(2).LineStyle));
            names = findobj(st.Figure, "Tag", "pc-diagram-name");
            testCase.verifyEqual(sort(string({names.String})), ["H curve" "LP curve"]);
            % One mark at both parameters, under the curves.
            now = testCase.one(st, "pc-diagram-now");
            testCase.assertClass(now, "matlab.graphics.primitive.Line");
            testCase.verifyEqual([now.XData now.YData], st.Plane.Params(1:2).');
            st.Plane.setParameter("b2", 0.25);
            now = testCase.one(st, "pc-diagram-now");
            testCase.verifyEqual(now.YData, 0.25);
            testCase.verifySameHandle(now.Parent.Children(end), now);
            key = string(testCase.one(st, "pc-diagram-key").Text);
            testCase.verifyEqual(key, "solid: LP; dashed: H; rings: special points; pink: values now");
        end

        function bothPointsOfATwoCycleAreDrawn(testCase)
            st = testCase.open(testCase.Logistic);
            r = st.Runner;
            r.setState(0.6);
            r.setBounds([2.5 3.6]);
            testCase.runNow(st);
            [b, j] = testCase.special(r, "PD");
            r.pickSpecial(b, j);
            r.setType("EP");
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            br = r.Branches{2};
            testCase.assertEqual(br.Iterate, 2);
            lines = findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$");
            x = [lines.XData];
            y = [lines.YData];
            at = abs(x - 3.6) < 1e-9;
            testCase.assertTrue(any(at), "no point at r = 3.6");
            testCase.verifyEqual(min(y(at)), (4.6 - sqrt(0.6 * 4.6)) / 7.2, AbsTol = 1e-3);
            % A click on the lower arm is the stored row.
            k = size(br.Alpha, 1);
            hit = r.clickDiagram(br.Alpha(k), min(y(at)));
            testCase.verifyEqual([hit.Branch hit.Index], [2 k]);
        end

        function diagramTakesAndKeepsWhatIsTypedInMore(testCase)
            st = testCase.open(testCase.Hopf);
            st.Runner.setMore("Hmax = 0.2");
            testCase.diagram(st);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-more").Value), ...
                "Hmax = 0.2", st.Status);
            testCase.verifyEqual(testCase.option(st.Runner.LastCall, "Hmax"), 0.2, ...
                "the button takes the Hmax of More");
        end

        function theOtherPointsOfAMapCycleAreComputedOnce(testCase)
            st = testCase.open(testCase.Logistic);
            r = st.Runner;
            r.setState(0.6);
            r.setBounds([2.5 3.6]);
            testCase.runNow(st);
            [b, j] = testCase.special(r, "PD");
            r.pickSpecial(b, j);
            r.setType("EP");
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 2, st.Status);
            % Each click draws the diagram again.
            r.pickPoint(2, 2);
            r.pickPoint(2, 3);
            testCase.verifyEqual(r.ImagesComputed, 1);
        end

        function warningsAreGroupedAndTheAdviceComesFirst(testCase)
            in = ["could not locate NS between points 1 and 2"
                "could not refine H near point 3"
                "could not locate NS between points 7 and 8"
                "3 of 9 points have no trivial Floquet multiplier within 1e-2 of 1 (largest distance 2.000e-02); the mesh is too coarse, increase NTST or NCOL"];
            out = phasecont.app.RunPanel.groupWarnings(in);
            testCase.verifyEqual(out, [ ...
                "Increase NTST or NCOL, the mesh is too coarse: 3 of 9 points have no trivial Floquet multiplier within 1e-2 of 1 (largest distance 2.000e-02)"
                "could not locate NS (2 places)"
                "could not refine H near point 3"]);
        end

        function theFullListIsBehindAButton(testCase)
            st = testCase.open(testCase.FHN);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 0.7]);
            testCase.runNow(st);
            testCase.verifyEqual(string(testCase.one(st, "pc-run-warnings").Visible), "off");
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            % 10 intervals are too few for these cycles.
            r.setMesh(10, 4);
            testCase.runNow(st);
            testCase.assertNotEmpty(r.Branches{2}.Warnings, st.Status);
            % The cycles of an ODE are not dotted.
            testCase.verifyEmpty(findobj(st.Figure, "-regexp", "Tag", ...
                "^pc-diagram-(stable|unstable)$", "LineStyle", ":"));
            button = testCase.one(st, "pc-run-warnings");
            testCase.verifyEqual(string(button.Visible), "on");
            testCase.press(st, "pc-run-warnings");
            list = findall(groot, "Tag", "pc-run-warnings-list");
            testCase.assertNumElements(list, 1);
            text = strjoin(string(list.Value), newline);
            for w = r.Branches{2}.Warnings(:).'
                testCase.verifySubstring(text, w);
            end
            f = ancestor(list, "figure");
            delete(st);
            testCase.verifyFalse(isvalid(f));
        end

        % ---- the layout ----

        function theParametersBoxGrowsWithItsRows(testCase)
            st = testCase.open(testCase.Eight);
            testCase.resize(st, 1400, 850);
            col = st.Panels.Parameters.Parent;
            testCase.verifyGreaterThanOrEqual(col.RowHeight{2}, 59 + 23 * 8);
            testCase.resize(st, 1100, 700);
            testCase.verifyLessThanOrEqual(col.RowHeight{2}, round(0.35 * 700));
            testCase.verifyGreaterThanOrEqual(col.RowHeight{2}, 150);
        end

        function theEnsembleMenuIsReadBesideTheDiagram(testCase)
            st = testCase.hopfDiagram();
            testCase.resize(st, 900, 600);
            st.show("Ensemble");
            drawnow;
            menu = testCase.one(st, "pc-ens-show");
            % A hidden window lays out a moment later; until then a control
            % reports the default position.
            t = tic;
            at = getpixelposition(menu);
            while toc(t) < 20 && isequal(at, [100 100 100 22])
                pause(0.1);
                drawnow;
                at = getpixelposition(menu);
            end
            testCase.assertNotEqual(at, [100 100 100 22], "the window was not laid out");
            % "End states" and the arrow need about 90 pixels.
            testCase.verifyGreaterThanOrEqual(at(3), 90);
        end

        function aClickInADeeplyZoomedDiagramWorks(testCase)
            % The labels are placed again after the click, inside the zoom.
            st = testCase.hopfDiagram();
            r = st.Runner;
            ax = testCase.one(st, "pc-panel-Diagram");
            ax = findobj(ax, "Type", "axes");
            drawnow;
            pause(1);
            drawnow;
            ax.XLim = [-1e-10 1e-10];
            ax.YLim = [-1e-10 1e-10];
            hit = r.clickDiagram(0, 0);
            testCase.verifyNotEmpty(hit, st.Status);
            testCase.verifyEqual(ax.XLim, [-1e-10 1e-10]);
        end

        function aBranchOfTwoPointsIsDrawn(testCase)
            st = testCase.open(testCase.Hopf);
            r = st.Runner;
            r.setState([0 0]);
            r.setSteps(1);
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 1, st.Status);
            testCase.assertSize(r.Branches{1}.Alpha, [2 1]);
            testCase.verifySubstring(st.Status, "EP branch in mu: 2 points");
            testCase.verifyFalse(contains(st.Status, "failed"), st.Status);
        end

        function theHintBesideTheTabsIsNotCut(testCase)
            st = testCase.hopfDiagram();
            hint = testCase.one(st, "pc-diagram-hint");
            probe = figure(Visible = "off");
            testCase.addTeardown(@() delete(probe));
            e = text(axes(probe), 0, 0, hint.Text, Units = "pixels", ...
                FontUnits = "pixels", FontName = hint.FontName, FontSize = hint.FontSize);
            needed = e.Extent(3);
            st.show("Diagram");
            % Whole, or left out where the row has no room for it.
            for w = [640 720 760 900]
                testCase.resize(st, w, 600);
                st.show("Diagram");
                t = tic;
                last = [];
                for k = 1:400
                    drawnow
                    pause(0.05)
                    now = [hint.Parent.Position(3) hint.Position(3)];
                    if k > 20 && isequal(now, last) && now(1) < w
                        break
                    end
                    last = now;
                end
                testCase.assertLessThan(hint.Parent.Position(3), w, "not laid out");
                hidden = isequal(hint.Parent.ColumnWidth{end}, 0);
                testCase.verifyTrue(hidden || hint.Position(3) >= needed, ...
                    sprintf("width %d: the hint has %g of %g pixels", w, hint.Position(3), needed));
                testCase.verifyEqual(hidden, w == 640, sprintf("width %d", w));
            end
        end

        function theDiagramIsTallInALowNarrowWindow(testCase)
            st = testCase.hopfDiagram();
            testCase.resize(st, 900, 600);
            testCase.assertEqual(st.LayoutMode, "narrow");
            st.show("Run");
            drawnow;
            ax = findobj(st.Figure, "Tag", "pc-panel-Diagram");
            ax = findobj(ax, "Type", "axes");
            testCase.assertNumElements(ax, 1);
            testCase.verifyGreaterThan(ax.InnerPosition(4), 250);
            testCase.resize(st, 1920, 1080);
            testCase.verifyEqual(st.LayoutMode, "wide");
            tabs = testCase.one(st, "pc-run-tabs");
            testCase.verifyEqual(tabs.Layout.Row, 2);
            testCase.verifyEqual(tabs.Layout.Column, 1);
        end

        % ---- clicks ----

        function aClickOnALabelIsAClickOnItsPoint(testCase)
            st = testCase.hopfDiagram();
            testCase.resize(st, 1400, 850);
            st.show("Diagram");
            drawnow;
            r = st.Runner;
            t = findobj(st.Figure, "Tag", "pc-diagram-label", "String", "H");
            t = t(1);
            e = t.Extent;
            ax = t.Parent;
            st.Figure.SelectionType = "normal";
            ax.ButtonDownFcn(ax, struct("IntersectionPoint", [e(1) + 0.8 * e(3), e(2) + 0.8 * e(4), 0]));
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            testCase.verifyEqual(r.Type, "LC", st.Status);
            testCase.verifyEmpty(st.Figure.WindowButtonUpFcn);
        end

        function onlyAPlainLeftClickPicks(testCase)
            st = testCase.hopfDiagram();
            r = st.Runner;
            br = r.Branches{1};
            p = st.Plane.Params(1);
            k = size(br.Alpha, 1);
            ax = findobj(st.Figure, "Tag", "pc-diagram-stable");
            ax = ax(1).Parent;
            at = struct("IntersectionPoint", [br.Alpha(k), br.U(k, 1), 0]);
            for kind = ["alt" "extend" "open"]
                st.Figure.SelectionType = kind;
                ax.ButtonDownFcn(ax, at);
                % The right and the middle button start to move the diagram.
                if kind ~= "open"
                    st.Figure.WindowButtonUpFcn(st.Figure, struct());
                end
                testCase.verifyEmpty(st.Figure.WindowButtonUpFcn, kind);
            end
            testCase.verifyEqual(st.Plane.Params(1), p);
            % A drag: the release is elsewhere.
            st.Figure.SelectionType = "normal";
            ax.ButtonDownFcn(ax, at);
            r.releaseDiagram(st.Figure.CurrentPoint(1, 1:2) + [40 0]);
            testCase.verifyEqual(st.Plane.Params(1), p);
            ax.ButtonDownFcn(ax, at);
            st.Figure.WindowButtonUpFcn(st.Figure, struct());
            % The size of the axes is in the message: a click counts in pixels.
            t = findobj(ax, "Tag", "pc-diagram-label");
            testCase.verifyEqual(st.Plane.Params(1), br.Alpha(k), ...
                "axes at " + mat2str(round(getpixelposition(ax))) + ", XLim " ...
                + mat2str(ax.XLim, 4) + ", labels at " + strjoin(string(arrayfun( ...
                @(h) mat2str(h.Extent, 4), t, UniformOutput = false)), "; "));
        end

        function aClickInAWindowThatIsNotLaidOutPicksItsPoint(testCase)
            % Axes of 5 pixels: every point and label is within reach of the
            % click when those pixels are taken as they are.
            st = testCase.hopfDiagram();
            br = st.Runner.Branches{1};
            ax = findobj(st.Figure, "Tag", "pc-diagram-stable");
            ax = ax(1).Parent;
            g = ax.Parent;
            g.RowHeight = repmat({5}, size(g.RowHeight));
            g.ColumnWidth = repmat({5}, size(g.ColumnWidth));
            % The layout of a hidden window comes some time after drawnow.
            for k = 1:200
                drawnow
                pos = getpixelposition(ax);
                if min(pos(3:4)) < 100
                    break
                end
                pause(0.05)
            end
            testCase.assertLessThan(min(pos(3:4)), 100);
            for k = [size(br.Alpha, 1), 1]
                st.Figure.SelectionType = "normal";
                ax.ButtonDownFcn(ax, struct("IntersectionPoint", [br.Alpha(k), br.U(k, 1), 0]));
                st.Figure.WindowButtonUpFcn(st.Figure, struct());
                testCase.verifyEqual(st.Plane.Params(1), br.Alpha(k), mat2str(round(pos)));
            end
        end

        % ---- questions ----

        function theClearButtonAsksOverUnsavedBranches(testCase)
            st = testCase.hopfDiagram("on");
            asked = strings(0, 1);
            st.Confirm = @answerNo;
            testCase.press(st, "pc-diagram-clear");
            testCase.verifyNumElements(st.Runner.Branches, 2);
            testCase.assertNumElements(asked, 1);
            testCase.verifySubstring(asked, "Clear the diagram");
            st.Confirm = @(~, ~) true;
            testCase.press(st, "pc-diagram-clear");
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.diagram(st);
            st.Confirm = @(~, ~) error("test:asked", "a script was asked");
            st.Runner.clearDiagram();
            testCase.verifyEmpty(st.Runner.Branches);

            function tf = answerNo(~, message)
                asked(end+1, 1) = string(message);
                tf = false;
            end
        end

        function theLatexTabAsksOverUnsavedText(testCase)
            st = testCase.document("on");
            app = st.Latex;
            other = string(tempname) + ".tex";
            export = string(tempname) + ".tex";
            testCase.addTeardown(@() deleteIf([other export]));
            st.Confirm = @(~, ~) error("test:asked", "nothing to lose, but asked");
            testCase.pressText(st, "New");
            app.setSource("my report");
            fid = fopen(other, "w");
            fprintf(fid, "another document");
            fclose(fid);
            st.Confirm = @(~, ~) false;
            testCase.pressText(st, "New");
            testCase.verifyEqual(app.Source, "my report");
            app.openAsked(other);
            testCase.verifyEqual(app.Source, "my report");
            st.exportAsked(export);
            testCase.verifyEqual(app.Source, "my report");
            testCase.verifyTrue(isfile(export));
            testCase.verifySubstring(st.Status, "The LaTeX tab keeps its text.");
            st.Figure.CloseRequestFcn(st.Figure, struct());
            testCase.assertTrue(isvalid(st));
            % The methods for scripts never ask.
            app.openFile(other);
            testCase.verifyEqual(app.Source, "another document");
            st.Confirm = @(~, ~) error("test:asked", "saved text, but asked");
            app.openAsked(other);
            app.setSource("changed again");
            st.Confirm = @(~, ~) true;
            st.exportAsked(export);
            testCase.verifySubstring(app.Source, "\begin{document}");
            app.setSource("gone");
            testCase.pressText(st, "New");
            testCase.verifyNotEqual(app.Source, "gone");
        end

        function aHiddenLatexTabNeverAsks(testCase)
            st = testCase.document("off");
            st.Confirm = @(~, ~) error("test:asked", "a hidden window asked");
            st.Latex.setSource("my report");
            testCase.pressText(st, "New");
            testCase.verifyNotEqual(st.Latex.Source, "my report");
        end

        function theLatexTabNamesTheFileThatSaveWrites(testCase)
            st = testCase.document("off");
            label = testCase.one(st, "pc-latex-file");
            testCase.verifyEqual(string(label.Text), "Save asks for a file name.");
            file = string(tempname) + ".tex";
            testCase.addTeardown(@() deleteIf(file));
            st.Latex.saveFile(file);
            testCase.verifyEqual(string(label.Text), "Save writes " + st.Latex.File);
            testCase.verifyEqual(string(label.Tooltip), "Save writes " + st.Latex.File);
            st.Latex.newDocument();
            testCase.verifyEqual(string(label.Text), "Save asks for a file name.");
        end

        % ---- delay runs ----

        function theStateBoxShowsTheInitialValuesOfADelayModel(testCase)
            st = testCase.open(testCase.Wright);
            box = testCase.one(st, "pc-run-state");
            testCase.verifyEqual(string(box.Value), "0.1 0");
            testCase.verifyEqual(string(box.Enable), "on");
            r = st.Runner;
            r.setFree("a");
            r.setBounds([1 2]);
            r.setRoots(20, -1);
            testCase.runNow(st);
            testCase.verifyNumElements(r.Branches, 1, st.Status);
            [b, j] = testCase.special(r, "H");
            r.pickSpecial(b, j);
            testCase.verifyEqual(string(box.Value), "");
            st.Plane.setParameter("a", 1.1);
            testCase.verifyEmpty(r.Seed);
            testCase.verifyEqual(string(box.Value), "0.1 0");
            testCase.verifyEqual(string(testCase.one(testCase.open(testCase.Hopf), ...
                "pc-run-state").Value), "");
        end

        % ---- faults of the second look ----

        function theBoxesOfABranchPointRunAreUsed(testCase)
            st = testCase.open(testCase.Pitchfork);
            r = st.Runner;
            r.setState(0);
            r.setBounds([-1 1]);
            testCase.runNow(st);
            [b, j] = testCase.special(r, "BP");
            % Nothing changed by hand: the call of the branch, and the switch.
            r.pickSpecial(b, j);
            testCase.runNow(st);
            testCase.verifyEqual(testCase.option(r.LastCall, "Bounds"), [-1 1]);
            testCase.verifyEqual(testCase.option(r.LastCall, "Direction"), 1);
            testCase.assertNumElements(r.Branches, 3, st.Status);
            testCase.verifyEqual(max(r.Branches{3}.Alpha), 1, AbsTol = 1e-8);
            % What is typed after the click goes into the run.
            r.pickSpecial(b, j);
            r.setBounds([-1 0.5]);
            testCase.runNow(st);
            testCase.assertNumElements(r.Branches, 5, st.Status);
            testCase.verifyEqual(max(r.Branches{5}.Alpha), 0.5, AbsTol = 1e-8);
            r.pickSpecial(b, j);
            r.setDirection(-1);
            testCase.runNow(st);
            testCase.verifyEqual(testCase.option(r.LastCall, "Direction"), -1);
        end

        function copyAsScriptIsOffWhileAnEnsembleHoldsTheWindow(testCase)
            st = testCase.open(testCase.Hopf);
            st.claimBusy("ensemble");
            testCase.verifyEqual(string(testCase.one(st, "pc-tool-copy-as-script").Enable), "off");
            st.releaseBusy("ensemble");
            testCase.verifyEqual(string(testCase.one(st, "pc-tool-copy-as-script").Enable), "on");
        end
    end

    methods
        function pressText(testCase, st, text)
            b = findobj(st.Panels.LaTeX, "Type", "uibutton", "Text", text);
            testCase.assertNumElements(b, 1, text);
            b.ButtonPushedFcn(b, struct());
        end
    end
end

function deleteIf(files)
for f = files
    if isfile(f)
        delete(f);
    end
end
end
