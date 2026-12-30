classdef ManyCasesTest < matlab.unittest.TestCase
    % A session file may hold any number of cases. The bar makes buttons for
    % at most 200 of them and names them in linear work.

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end
    end

    methods
        function bar = makeBar(testCase)
            fig = uifigure(Visible = "off", Position = [100 100 830 60]);
            testCase.addTeardown(@() delete(fig));
            host = uigridlayout(fig, [1 1], Padding = [0 0 0 0]);
            bar = phasecont.app.CaseBar(host, @() struct("a", 1), @(~) [], @(~) []);
        end
    end

    methods (Test)
        function moreThanTwoHundredAreLeftOut(testCase)
            bar = testCase.makeBar();
            list = repmat(struct("Name", "x", "Values", struct("a", 1)), 1, 250);
            bar.setCases(list);
            names = string({bar.cases().Name});
            testCase.verifyEqual(names, ["x", "x (" + (2:200) + ")"]);
        end

        function aListOfTensOfThousandsIsTakenQuickly(testCase)
            bar = testCase.makeBar();
            list = repmat(struct("Name", "x", "Values", struct("a", 1)), 1, 20000);
            clock = tic;
            left = bar.setCases(list);
            testCase.verifyLessThan(toc(clock), 60);
            testCase.verifyEqual(left, 19800);
            testCase.verifyNumElements(bar.cases(), 200);
        end

        function namesAreThoseOfASearchThroughAllOfThem(testCase)
            % Written names that look like numbered ones included.
            given = ["a" "a (2)" "a" "a" "" "Case 5" "a (3)" "b" "a (2)" ...
                "" "b" "b (2)" "a (2) (2)" "a (2)" "Case 5"];
            expected = strings(1, 0);
            for k = 1:numel(given)
                name = given(k);
                if name == ""
                    name = "Case " + k;
                end
                base = name;
                n = 1;
                while any(expected == name)
                    n = n + 1;
                    name = base + " (" + n + ")";
                end
                expected(k) = name;
            end
            bar = testCase.makeBar();
            bar.setCases(struct("Name", cellstr(given), "Values", struct("a", 1)));
            testCase.verifyEqual(string({bar.cases().Name}), expected);
        end

        function theWindowSaysHowManyWereLeftOut(testCase)
            m = phasecont.Model.fromSource("par a=1" + newline + "x'=-a*x" ...
                + newline + "done" + newline);
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio(Visible = "off");
            testCase.addTeardown(@() delete(st));
            phasecont.app.PhasePlane(m, Studio = st, Visible = "off");
            list = repmat(struct("Name", "x", "Values", struct("a", 1)), 1, 300);
            note = st.loadCases(list);
            testCase.verifySubstring(note, "100 cases");
            testCase.verifySubstring(note, "not saved again");
            testCase.verifyNumElements(st.casesToSave(), 200);
            testCase.verifyEqual(st.loadCases(list(1:3)), "");
            testCase.verifySubstring(st.loadCases(list(1:201)), ...
                "1 case of the file was left out:");
        end
    end
end
