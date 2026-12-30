classdef StudioSliderTest < matlab.unittest.TestCase
    % Tests the sliders under the start row of the phase plane (parameters,
    % initial values and T), the line at the present value on the
    % bifurcation diagram and the Diagram button of a slider row
    % (docs/SPEC.md, section 8ao). The windows are hidden. A drag is played
    % by the callbacks that the slider runs: ValueChangingFcn while it
    % moves, ValueChangedFcn when it is let go.

    properties (Constant)
        % x(t) = x0 exp(a t), y(t) = y0 exp(-t).
        Linear = "par a=-1" + newline + "x'=a*x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Two = "par a=-1,b=-2" + newline + "x'=a*x" + newline + "y'=b*y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Forever = "@ total=4" + newline + "x'=-x" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
        Three = "x'=-x" + newline + "y'=-2*y" + newline + "z'=-3*z" + newline + ...
            "init x=1,y=1,z=1" + newline + "done" + newline
        Henon = "par a=1.4" + newline + "x(t+1)=1-a*x^2+y" + newline + "y(t+1)=0.3*x" + newline + ...
            "init x=0.1,y=0.1" + newline + "done" + newline
        % Two equilibria, x = +-sqrt(-a), that meet in a fold at a = 0.
        Fold = "par a=-1" + newline + "x'=a+x^2" + newline + "init x=-1" + newline + ...
            "done" + newline
        One = "par a=1" + newline + "x'=a-x" + newline + "init x=0.5" + newline + ...
            "done" + newline
        Forced = "par a=1" + newline + "x'=-a*x+sin(t)" + newline + "y'=x" + newline + ...
            "init x=0,y=0" + newline + "done" + newline
        Delayed = "par a=1" + newline + "x'=-a*delay(x,1)+y" + newline + "y'=-y" + newline + ...
            "init x=1,y=1" + newline + "done" + newline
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
            testCase.Temp = t.Folder;
        end
    end

    methods
        function [st, p, m] = open(testCase, text)
            m = phasecont.Model.fromSource(text);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function h = one(testCase, st, tag)
            h = findobj(st.Figure, "Tag", tag);
            testCase.assertNumElements(h, 1, "one control " + tag);
        end

        function push(testCase, st, tag)
            b = testCase.one(st, tag);
            b.ButtonPushedFcn(b, struct());
        end

        function type(testCase, st, tag, value)
            f = testCase.one(st, tag);
            f.Value = value;
            f.ValueChangedFcn(f, struct());
        end

        function target(testCase, st, row, code)
            d = testCase.one(st, "pc-slider-target-" + row);
            d.Value = char(code);
            d.ValueChangedFcn(d, struct());
        end

        function drag(testCase, st, row, value)
            s = testCase.one(st, "pc-slider-" + row);
            s.ValueChangingFcn(s, struct("Value", value));
        end

        function letGo(testCase, st, row, value)
            s = testCase.one(st, "pc-slider-" + row);
            s.ValueChangedFcn(s, struct("Value", value));
        end

        function v = boxValue(testCase, st, row)
            v = testCase.one(st, "pc-slider-value-" + row).Value;
        end

        function lim = limits(testCase, st, row)
            lim = testCase.one(st, "pc-slider-" + row).Limits;
        end

        function r = runs(~, p)
            r = p.Items(cellfun(@(c) isa(c, "phasecont.Trajectory"), p.Items));
        end

        function e = points(~, p)
            e = p.Items(cellfun(@(c) isa(c, "phasecont.Point"), p.Items));
        end

        function t = paramValue(testCase, st, row)
            tbl = findobj(st.Panels.Parameters, "Type", "uitable");
            testCase.assertNumElements(tbl, 1);
            t = tbl.Data.Value(row);
        end

        function v = option(~, call, name)
            % The value of the option NAME in a stored continuation call.
            at = find(cellfun(@(a) (isstring(a) || ischar(a)) && isscalar(string(a)) ...
                && string(a) == name, call), 1);
            v = call{at + 1};
        end

        function once(~, p, action)
            p.RerunHook = [];
            action();
        end

        function [st, p] = threeRuns(testCase)
            % Runs from x = 1, 2, 3 of the linear model with T = 2.
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.showEquilibria(false);
            for k = 1:3
                p.clickAt(k, 1);
            end
        end
    end

    methods (Test)
        % ---- the rows ----

        function theFirstRowSlidesTheFirstParameter(testCase)
            st = testCase.open(testCase.Two);
            d = testCase.one(st, "pc-slider-target-1");
            testCase.verifyEqual(string(d.Items), ["a" "b" "x(0)" "y(0)" "T"]);
            testCase.verifyEqual(string(d.Value), "p:a");
            testCase.verifyEqual(testCase.boxValue(st, 1), -1);
            testCase.verifyEqual(testCase.limits(st, 1), [-2 1]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, -2);
            testCase.verifyEqual(testCase.one(st, "pc-slider-to-1").Value, 1);
            s = testCase.one(st, "pc-slider-1");
            testCase.verifyEqual(s.Value, -1);
            testCase.verifyEmpty(s.MajorTicks);
            testCase.verifyEmpty(s.MinorTicks);
        end

        function withoutParametersTheFirstRowIsTheFirstState(testCase)
            st = testCase.open(testCase.Three);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "s:x");
            testCase.verifyEqual(testCase.boxValue(st, 1), 1);
            testCase.verifyEqual(testCase.limits(st, 1), [0 2]);
            testCase.verifyFalse(logical(testCase.one(st, "pc-slider-diagram-1").Visible));
        end

        function rowsCanBeAddedAndRemoved(testCase)
            [st, p] = testCase.open(testCase.Two);
            h = @() sum([p.stripGrid().RowHeight{:}]);
            one = h();
            testCase.push(st, "pc-slider-add");
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-2").Value), "p:b");
            testCase.push(st, "pc-slider-add");
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-3").Value), "s:x");
            testCase.verifyGreaterThan(h(), one + 40);
            testCase.verifyFalse(logical(testCase.one(st, "pc-slider-add").Enable));
            testCase.target(st, 3, "t");
            testCase.push(st, "pc-slider-remove-2");
            testCase.verifyEmpty(findobj(st.Figure, "Tag", "pc-slider-3"));
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-2").Value), "t");
            testCase.verifyTrue(logical(testCase.one(st, "pc-slider-add").Enable));
            testCase.push(st, "pc-slider-remove-2");
            testCase.verifyEqual(h(), one);
        end

        function theTargetListsTipSaysTheWholeName(testCase)
            % The list is narrow and cuts a long name, so its tip says the
            % whole name, also after another value is picked.
            st = testCase.open(join(["x' = -death_rate_of_prey*x"
                "y' = -death_rate_of_predator*y"
                "par death_rate_of_prey=1, death_rate_of_predator=2"
                "init x=1, y=1"
                "done"], newline) + newline);
            tip = @() string(testCase.one(st, "pc-slider-target-1").Tooltip);
            testCase.verifyTrue(startsWith(tip(), "death_rate_of_prey: "), tip());
            testCase.target(st, 1, "p:death_rate_of_predator");
            testCase.verifyTrue(startsWith(tip(), "death_rate_of_predator: "), tip());
        end

        function theStripIsOnlyAsTallAsItsRows(testCase)
            % Under the plot tabs: the start row and the slider rows, with no
            % empty space between them that would squeeze the plot.
            st = testCase.open(testCase.Two);
            grid = testCase.one(st, "pc-plane-tabs").Parent;
            testCase.verifyEqual(grid.RowHeight{2}, 26 + 2 + 26);
            testCase.push(st, "pc-slider-add");
            testCase.push(st, "pc-slider-add");
            testCase.verifyEqual(grid.RowHeight{2}, 26 + 2 + 3 * 26 + 2 * 2);
        end

        function aTypedValueWidensTheRange(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.type(st, "pc-slider-value-1", 7);
            testCase.verifyEqual(p.Params, 7);
            testCase.verifyEqual(testCase.paramValue(st, 1), 7);
            testCase.verifyEqual(testCase.limits(st, 1), [-2 7]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-to-1").Value, 7);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Value, 7);
            % A change from somewhere else widens it too, and never errors.
            p.setParameter("a", -30);
            testCase.verifyEqual(testCase.boxValue(st, 1), -30);
            testCase.verifyEqual(testCase.limits(st, 1), [-30 7]);
        end

        function theRangeBoxesSetTheLimits(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.type(st, "pc-slider-to-1", 5);
            testCase.type(st, "pc-slider-from-1", -5);
            testCase.verifyEqual(testCase.limits(st, 1), [-5 5]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Value, -1);
            testCase.verifyEqual(p.Params, -1, "the range changes no value");
            testCase.type(st, "pc-slider-from-1", 6);
            testCase.verifyEqual(testCase.limits(st, 1), [-5 5]);
            testCase.verifyEqual(testCase.one(st, "pc-slider-from-1").Value, -5);
            testCase.verifySubstring(p.Status, "from");
        end

        % ---- a parameter ----

        function draggingAParameterRedrawsTheRunsAndReleaseSolvesAll(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(2);
            p.clickAt(1, 1);
            p.findEquilibrium(0.1, 0.1);
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, -0.5);
            testCase.verifyEqual(testCase.boxValue(st, 1), -0.5);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.X(end, 1), exp(-1), AbsTol = 1e-7);
            h = findobj(p.Axes, "Tag", "pc-trajectory");
            testCase.assertNumElements(h, 1);
            testCase.verifyEqual(h.XData(end), exp(-1), AbsTol = 1e-7);
            testCase.letGo(st, 1, -0.5);
            % The table follows when the knob is let go.
            testCase.verifyEqual(testCase.paramValue(st, 1), -0.5);
            e = testCase.points(p);
            testCase.assertNumElements(e, 1);
            testCase.verifyEqual(sort(real(e{1}.Eigenvalues)), [-1; -0.5], AbsTol = 1e-10);
            testCase.verifyNumElements(testCase.runs(p), 1);
        end

        function aDraggedValueIsRoundedToTheSliderStep(testCase)
            [st, p] = testCase.open(testCase.Linear);
            testCase.drag(st, 1, -0.1234567);
            testCase.verifyEqual(p.Params, -0.123, AbsTol = 1e-15);
            testCase.verifyEqual(testCase.boxValue(st, 1), -0.123, AbsTol = 1e-15);
            testCase.letGo(st, 1, -0.1234567);
            testCase.verifyEqual(p.Params, -0.123, AbsTol = 1e-15);
        end

        function aDragStepOutOfTimeLeavesRunsForTheRelease(testCase)
            [st, p] = testCase.threeRuns();
            p.DragBudget = 0;
            testCase.drag(st, 1, -0.5);
            tr = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.P, tr), [-0.5 -1 -1]);
            testCase.verifyNumElements(findobj(p.Axes, "Tag", "pc-trajectory"), 3);
            testCase.verifySubstring(p.Status, "let go");
            testCase.letGo(st, 1, -0.5);
            tr = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.P, tr), [-0.5 -0.5 -0.5]);
            testCase.verifyFalse(contains(p.Status, "let go"));
        end

        function movesThatComeInDuringAStepEndAtTheLastValue(testCase)
            [st, p] = testCase.threeRuns();
            % A slow step must not leave runs for the release.
            p.DragBudget = Inf;
            seen = zeros(1, 0);
            function twoMoves()
                testCase.drag(st, 1, -0.3);
                testCase.drag(st, 1, -0.2);
                % Those two only stored their value and returned.
                seen = [p.Params, cellfun(@(r) r.P, testCase.runs(p))];
            end
            p.RerunHook = @() testCase.once(p, @twoMoves);
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(seen(1), -0.5);
            testCase.verifyEqual(p.Params, -0.2);
            testCase.verifyEqual(cellfun(@(r) r.P, testCase.runs(p)), [-0.2 -0.2 -0.2]);
            testCase.verifyEqual(testCase.boxValue(st, 1), -0.2);
            % The thumb is the mouse's until it is let go.
            testCase.letGo(st, 1, -0.2);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Value, -0.2);
        end

        function aReleaseDuringAStepIsNotLost(testCase)
            [st, p] = testCase.threeRuns();
            p.findEquilibrium(0.1, 0.1);
            p.DragBudget = 0;
            p.RerunHook = @() testCase.once(p, @() testCase.letGo(st, 1, -0.25));
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, -0.25);
            testCase.verifyEqual(cellfun(@(r) r.P, testCase.runs(p)), [-0.25 -0.25 -0.25]);
            e = testCase.points(p);
            testCase.verifyEqual(sort(real(e{1}.Eigenvalues)), [-1; -0.25], AbsTol = 1e-10);
        end

        % ---- an initial value ----

        function draggingAStartValueUpdatesItsRunAndDrawsOneWhenThereIsNone(testCase)
            [st, p] = testCase.open(testCase.Three);
            p.setT(2);
            testCase.drag(st, 1, 0.5);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [0.5; 1; 1]);
            testCase.verifyEqual(p.Slice(1), 0.5);
            testCase.verifyEqual(findobj(st.Figure, "Tag", "pc-init-value", "-and", "Visible", "on", "UserData", "x").Value, 0.5);
            testCase.drag(st, 1, 0.25);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [0.25; 1; 1]);
            % A clicked run is left alone, and the run from the start values
            % stays the one that moves, also after an edit computed it again.
            p.clickAt(1.5, 1.5);
            testCase.push(st, "pc-t-double");
            testCase.drag(st, 1, 0.75);
            testCase.letGo(st, 1, 0.75);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 2);
            testCase.verifyEqual(tr{1}.X0, [0.75; 1; 1]);
            testCase.verifyEqual(tr{2}.X0, [1.5; 1.5; 1]);
            testCase.verifyEqual(tr{1}.T(end), 4, AbsTol = 1e-12);
            % A state off the plane: the slice table and the run take it.
            testCase.target(st, 1, "s:z");
            testCase.drag(st, 1, 0.5);
            tbl = findobj(st.Panels.Slice, "Type", "uitable");
            testCase.verifyEqual(tbl.Data.Value, 0.5);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.X0, [0.75; 1; 0.5]);
            testCase.verifyEqual(tr{2}.X0, [1.5; 1.5; 1]);
        end

        function aRunFromBothDirectionsMovesAsBoth(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.setT(1);
            p.setDirection("Both");
            testCase.push(st, "pc-run-initial");
            testCase.target(st, 1, "s:x");
            testCase.drag(st, 1, 0.5);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 2);
            testCase.verifyEqual([tr{1}.X0 tr{2}.X0], [0.5 0.5; 1 1]);
            testCase.verifyEqual([tr{1}.T(end) tr{2}.T(end)], [1 -1], AbsTol = 1e-12);
        end

        function aStartValueThatIsMissingIsAskedFor(testCase)
            [st, p] = testCase.open(testCase.Forever);
            p.setStart("y", []);
            testCase.target(st, 1, "s:y");
            testCase.verifyEmpty(testCase.boxValue(st, 1));
            testCase.verifyTrue(isnan(p.Slice(2)), "a row writes no value by itself");
            testCase.target(st, 1, "s:x");
            testCase.drag(st, 1, 0.5);
            testCase.verifyEmpty(p.Items);
            testCase.verifySubstring(p.Status, "Enter an initial value for y first.");
            testCase.verifyTrue(isnan(p.Slice(2)));
            testCase.target(st, 1, "s:y");
            testCase.drag(st, 1, 0.25);
            tr = testCase.runs(p);
            testCase.assertNumElements(tr, 1);
            testCase.verifyEqual(tr{1}.X0, [0.5; 0.25]);
        end

        % ---- T ----

        function theTSliderTheBoxAndTheButtonsAgree(testCase)
            [st, p] = testCase.open(testCase.Linear);
            p.clickAt(1, 1);
            testCase.target(st, 1, "t");
            testCase.verifyEqual(testCase.boxValue(st, 1), 20);
            testCase.verifyEqual(testCase.limits(st, 1), [0.2 40]);
            testCase.drag(st, 1, 5);
            testCase.verifyEqual(p.T, 5);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "5");
            testCase.verifyFalse(logical(testCase.one(st, "pc-t-default").Visible));
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T(end), 5, AbsTol = 1e-12);
            testCase.letGo(st, 1, 5);
            testCase.push(st, "pc-t-double");
            testCase.verifyEqual(testCase.boxValue(st, 1), 10);
            testCase.verifyEqual(testCase.one(st, "pc-slider-1").Value, 10);
            testCase.type(st, "pc-t-field", '100');
            testCase.verifyEqual(testCase.boxValue(st, 1), 100);
            testCase.verifyEqual(testCase.limits(st, 1), [0.2 200]);
            testCase.type(st, "pc-slider-value-1", 8);
            testCase.verifyEqual(p.T, 8);
            testCase.verifyEqual(string(testCase.one(st, "pc-t-field").Value), "8");
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T(end), 8, AbsTol = 1e-12);
            testCase.type(st, "pc-slider-value-1", -3);
            testCase.verifyEqual(p.T, 8);
            testCase.verifyEqual(testCase.boxValue(st, 1), 8);
            testCase.verifySubstring(p.Status, "positive");
        end

        function aTDragOutOfTimeIsFinishedByTheRelease(testCase)
            [st, p] = testCase.threeRuns();
            p.DragBudget = 0;
            testCase.target(st, 1, "t");
            testCase.drag(st, 1, 3);
            tr = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.T(end), tr), [3 2 2], AbsTol = 1e-12);
            testCase.letGo(st, 1, 3);
            tr = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.T(end), tr), [3 3 3], AbsTol = 1e-12);
        end

        function aMapSlidesNAsAWholeNumber(testCase)
            [st, p] = testCase.open(testCase.Henon);
            testCase.target(st, 1, "t");
            testCase.verifyEmpty(testCase.boxValue(st, 1));
            testCase.verifyFalse(logical(testCase.one(st, "pc-slider-1").Enable));
            testCase.verifyEmpty(p.T);
            d = testCase.one(st, "pc-slider-target-1");
            testCase.verifyEqual(string(d.Items), ["a" "x(0)" "y(0)" "N"]);
            testCase.type(st, "pc-slider-value-1", 6);
            testCase.verifyEqual(p.T, 6);
            testCase.verifyTrue(logical(testCase.one(st, "pc-slider-1").Enable));
            testCase.push(st, "pc-run-initial");
            testCase.drag(st, 1, 10.7);
            testCase.verifyEqual(p.T, 11);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.T, (0:11).');
        end

        % ---- what a drag must survive ----

        function slidersAreOffWhileAJobRuns(testCase)
            st = testCase.open(testCase.Linear);
            tags = ["pc-slider-1" "pc-slider-target-1" "pc-slider-value-1" "pc-slider-add" "pc-slider-diagram-1"];
            st.claimBusy("replay");
            for tag = tags
                testCase.verifyFalse(logical(testCase.one(st, tag).Enable), tag);
            end
            st.releaseBusy("replay");
            for tag = tags
                testCase.verifyTrue(logical(testCase.one(st, tag).Enable), tag);
            end
        end

        function aDragDuringAJobSaysSoAndChangesNothing(testCase)
            [st, p] = testCase.open(testCase.Linear);
            st.claimBusy("replay");
            testCase.drag(st, 1, -0.5);
            st.releaseBusy("replay");
            testCase.verifyEqual(p.Params, -1);
            testCase.verifySubstring(p.Status, "going");
        end

        function theThumbBelongsToTheMouseUntilItIsLetGo(testCase)
            % A value written to the slider during a drag reaches the window
            % after the newer places of the mouse, and the thumb went back
            % there: the box said 3.004 and the thumb stood at 2.04.
            [st, p] = testCase.open(testCase.Linear);
            s = testCase.one(st, "pc-slider-1");
            before = s.Value;
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, -0.5);
            testCase.verifyEqual(testCase.boxValue(st, 1), -0.5);
            testCase.verifyEqual(s.Value, before, "nothing is written while the mouse holds the thumb");
            testCase.letGo(st, 1, -0.25);
            testCase.verifyEqual(s.Value, -0.25, "the thumb stands at the value when it is let go");
        end

        function aTypedValueMovesTheThumbAfterALostRelease(testCase)
            st = testCase.open(testCase.Linear);
            s = testCase.one(st, "pc-slider-1");
            testCase.drag(st, 1, -0.5);
            testCase.type(st, "pc-slider-value-1", -0.75);
            testCase.verifyEqual(s.Value, -0.75);
        end

        function deletingTheWindowDuringADragEndsQuietly(testCase)
            [st, p] = testCase.threeRuns();
            p.RerunHook = @() testCase.once(p, @() delete(st));
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", -0.5));
            testCase.verifyFalse(isvalid(st));
            testCase.verifyFalse(isvalid(p));
        end

        function checkDuringADragShowsTheNewModel(testCase)
            st = phasecont.app.Studio("Visible", "off");
            testCase.addTeardown(@() delete(st));
            st.Editor.setEquations("x' = c*x" + newline + "y' = -y");
            st.Editor.setParameters("c = -1");
            st.Editor.setInitial("x = 1, y = 1");
            testCase.assertTrue(st.Editor.check());
            p = st.Plane;
            p.setT(2);
            p.clickAt(1, 1);
            st.Editor.setParameters("c = -2");
            p.RerunHook = @() testCase.once(p, @() testCase.assertTrue(st.Editor.check()));
            s = testCase.one(st, "pc-slider-1");
            s.ValueChangingFcn(s, struct("Value", -0.5));
            testCase.verifyFalse(isvalid(p));
            testCase.verifyEqual(st.Plane.Params, -2);
            % The runs are those of the new model: the opening run and the
            % click, each from its own start with the new c.
            items = st.Plane.Items;
            testCase.assertNumElements(items, 2);
            testCase.verifyEqual(cellfun(@(c) c.P, items), [-2 -2]);
            testCase.verifyEqual(cellfun(@(c) c.T(end), items), [20 2], AbsTol = 1e-12);
            testCase.verifyEqual([items{1}.X0 items{2}.X0], ones(2));
            testCase.verifyEqual(numel(findobj(st.Plane.Axes, "Tag", "pc-trajectory")), 2);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Value), "p:c");
            testCase.verifyEqual(testCase.boxValue(st, 1), -2);
        end

        function anOpenSessionDuringADragKeepsTheSession(testCase)
            [st, p] = testCase.threeRuns();
            file = fullfile(testCase.Temp, "two.pcsession.json");
            other = phasecont.Model.fromSource(testCase.Two);
            testCase.addTeardown(@() delete(other));
            save(phasecont.Session(other, {phasecont.simulate(other, [7 7], [0 1])}), file);
            p.RerunHook = @() testCase.once(p, @() st.openSession(file));
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, [-1; -2]);
            testCase.verifyEqual(p.Items{1}.X0, [7; 7]);
            testCase.verifyEqual(string(testCase.one(st, "pc-slider-target-1").Items), ["a" "b" "x(0)" "y(0)" "T"]);
            % The strip still moves afterwards.
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params(1), -0.5);
        end

        function aSecondSliderMovedDuringAStepKeepsTheFirstRelease(testCase)
            [st, p] = testCase.open(testCase.Two);
            p.setT(2);
            p.clickAt(1, 1);
            testCase.push(st, "pc-slider-add");
            testCase.target(st, 2, "p:b");
            % While the first step computes, the first slider is let go and
            % the second one moves.
            p.RerunHook = @() testCase.once(p, @() twoMoves(testCase, st));
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, [-0.75; -3]);
            tr = testCase.runs(p);
            testCase.verifyEqual(tr{1}.P, [-0.75; -3]);
            function twoMoves(tc, w)
                tc.letGo(w, 1, -0.75);
                tc.drag(w, 2, -3);
            end
        end

        function aWaitingValueStaysWithItsOwnTarget(testCase)
            [st, p] = testCase.open(testCase.Two);
            p.setT(2);
            p.clickAt(1, 1);
            % The slider is let go while its step computes, and the row then
            % takes another target.
            p.RerunHook = @() testCase.once(p, @() moveAndPick(testCase, st));
            testCase.drag(st, 1, -0.5);
            testCase.verifyEqual(p.Params, [-0.75; -2]);
            function moveAndPick(tc, w)
                tc.letGo(w, 1, -0.75);
                tc.target(w, 1, "p:b");
            end
        end

        function aDragBackToItsStartIsFinishedByTheRelease(testCase)
            [st, p] = testCase.threeRuns();
            p.DragBudget = 0;
            testCase.drag(st, 1, -0.5);
            testCase.drag(st, 1, -1);
            testCase.letGo(st, 1, -1);
            tr = testCase.runs(p);
            testCase.verifyEqual(cellfun(@(r) r.P, tr), [-1 -1 -1]);
        end

        function aTypedValueThatIsNotFiniteIsRefused(testCase)
            [st, p] = testCase.threeRuns();
            testCase.target(st, 1, "t");
            testCase.type(st, "pc-slider-value-1", Inf);
            testCase.verifyEqual(p.T, 2);
            testCase.verifyEqual(testCase.boxValue(st, 1), 2);
            testCase.verifySubstring(p.Status, "finite");
            testCase.verifyNumElements(testCase.runs(p), 3);
            testCase.target(st, 1, "s:x");
            x = p.Slice(1);
            testCase.type(st, "pc-slider-value-1", -Inf);
            testCase.verifyEqual(p.Slice(1), x);
            testCase.verifySubstring(p.Status, "finite");
            testCase.verifyNumElements(testCase.runs(p), 3);
            testCase.target(st, 1, "p:a");
            testCase.type(st, "pc-slider-value-1", Inf);
            testCase.verifyEqual(p.Params, -1);
            testCase.verifyEqual(testCase.boxValue(st, 1), -1);
        end

        % ---- the diagram ----

        function theDiagramButtonIsOnParameterRowsOfModelsThatCanContinue(testCase)
            st = testCase.open(testCase.Linear);
            b = @() testCase.one(st, "pc-slider-diagram-1");
            testCase.verifyTrue(logical(b().Visible));
            testCase.verifyTrue(logical(b().Enable));
            testCase.target(st, 1, "s:x");
            testCase.verifyFalse(logical(b().Visible));
            testCase.target(st, 1, "t");
            testCase.verifyFalse(logical(b().Visible));
            st = testCase.open(testCase.Forced);
            b = testCase.one(st, "pc-slider-diagram-1");
            testCase.verifyTrue(logical(b.Visible));
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "uses t");
            [st, p] = testCase.open(testCase.Delayed);
            b = testCase.one(st, "pc-slider-diagram-1");
            testCase.verifyFalse(logical(b.Enable));
            testCase.verifySubstring(string(b.Tooltip), "delay");
            testCase.drag(st, 1, 0.5);
            testCase.verifyEqual(p.Params, 0.5);
        end

        function oneButtonPressDrawsTheFoldWithBothDirections(testCase)
            [st, p] = testCase.open(testCase.Fold);
            testCase.type(st, "pc-slider-from-1", -2);
            testCase.type(st, "pc-slider-to-1", 1);
            p.setWindow([-2 2 -1 1]);
            testCase.verifyNumElements(p.AutoEquilibria, 2);
            % Two equilibria and no pick: one press follows the branch of
            % both, which goes through the fold, once.
            testCase.push(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Runner.waitRun(60));
            testCase.verifyNumElements(st.Runner.Branches, 2);
            testCase.verifySubstring(st.Status, "1 equilibrium found on a branch already drawn");
            % A press from a picked one replaces that diagram.
            p.selectPoint(find([p.AutoEquilibria.U] < 0));
            testCase.push(st, "pc-slider-diagram-1");
            r = st.Runner;
            testCase.assertTrue(r.waitRun(60));
            testCase.assertNumElements(r.Branches, 2);
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(cellfun(@(c) testCase.option(c, "Direction"), r.BranchCalls), [1 -1]);
            for k = 1:2
                br = r.Branches{k};
                testCase.verifyEqual(br.Stop, "Bounds");
                testCase.verifyEqual(br.Alpha(end), -2, "branch " + k, AbsTol = 1e-6);
                testCase.verifyGreaterThanOrEqual(min(br.Alpha), -2 - 1e-6);
                testCase.verifyLessThanOrEqual(max(br.Alpha), 1 + 1e-6);
            end
            labels = findobj(st.Figure, "Tag", "pc-diagram-label");
            testCase.assertNumElements(labels, 1);
            testCase.verifyEqual(string(labels.String), "LP");
            testCase.verifyEqual(labels.Position(1), 0, AbsTol = 0.1);
            sp = r.Branches{1}.Specials;
            testCase.verifyEqual(sp(1).P, 0, AbsTol = 1e-8);
            testCase.verifySubstring(st.Status, "LP");
        end

        function theLineOnTheDiagramFollowsTheParameter(testCase)
            [st, p] = testCase.open(testCase.One);
            now = @() findobj(st.Figure, "Tag", "pc-diagram-now");
            testCase.verifyEmpty(now(), "no line on an empty diagram");
            testCase.type(st, "pc-slider-from-1", 0);
            testCase.type(st, "pc-slider-to-1", 3);
            % One equilibrium in the list needs no pick.
            testCase.push(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Runner.waitRun(60));
            testCase.assertNumElements(st.Runner.Branches, 2);
            testCase.assertNumElements(now(), 1);
            testCase.verifyEqual(now().Value, 1);
            p.setParameter("a", 2);
            testCase.verifyEqual(now().Value, 2);
            testCase.drag(st, 1, 1.5);
            testCase.verifyEqual(now().Value, 1.5);
            st.setTheme("dark");
            testCase.verifyNumElements(now(), 1);
            st.Runner.clearDiagram();
            testCase.verifyEmpty(now());
        end

        function cancelStopsTheSecondRunToo(testCase)
            % A chain of 120 states, so that a run of 1000 steps still goes
            % when Cancel is pressed.
            n = 120;
            eq = "v" + (2:n) + "'=v" + (1:n-1) + "-v" + (2:n);
            text = "par a=1" + newline + "v1'=a-v1" + newline + strjoin(eq, newline) ...
                + newline + "init " + strjoin("v" + (1:n) + "=1", ",") + newline + "done" + newline;
            [st, p] = testCase.open(text);
            testCase.assertNumElements(p.AutoEquilibria, 1);
            testCase.type(st, "pc-slider-from-1", -1e6);
            testCase.type(st, "pc-slider-to-1", 1e6);
            r = st.Runner;
            % No step of the timer: on a fast computer it would end the run
            % before the test acts.
            r.FirstTick = 1000;
            testCase.push(st, "pc-slider-diagram-1");
            testCase.assertTrue(st.Busy);
            r.cancel();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertNumElements(r.Branches, 1);
            testCase.verifyEqual(r.Branches{1}.Stop, "Cancelled");
            testCase.verifyFalse(st.Busy);
            testCase.verifyEqual(testCase.option(r.LastCall, "Direction"), 1);
        end

        function aValueOutsideTheRangeIsNotRun(testCase)
            [st, p] = testCase.open(testCase.One);
            testCase.type(st, "pc-slider-from-1", 2);
            testCase.verifySubstring(p.Status, "from");
            testCase.type(st, "pc-slider-to-1", 3);
            testCase.type(st, "pc-slider-from-1", 2);
            testCase.push(st, "pc-slider-diagram-1");
            testCase.verifyFalse(st.Busy);
            testCase.verifyEmpty(st.Runner.Branches);
            testCase.verifySubstring(p.Status, "outside");
        end
    end
end
