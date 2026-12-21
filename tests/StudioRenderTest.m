classdef StudioRenderTest < matlab.unittest.TestCase
    % Exports Studio to PNG files in the light and the dark theme at two
    % window sizes and checks that each file exists, is large enough, is not
    % one flat color, and that the plane and the diagram have something in
    % them. The files go to build/studio-shots/ (not into git) and are meant
    % to be looked at by the developer; the test does not compare pixels.

    properties
        Root
        Shots
    end

    methods (TestClassSetup)
        function setup(testCase)
            testCase.Root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "tests")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(testCase.Root, "toolbox")));
            f = testCase.applyFixture(fixtures.BinFixture);
            testCase.assumeTrue(isfile(fullfile(f.Bin, "pckern." + mexext)), ...
                "pckern has not been built (run buildtool mex)");
            testCase.Shots = fullfile(testCase.Root, "build", "studio-shots");
            if ~isfolder(testCase.Shots)
                mkdir(testCase.Shots);
            end
        end
    end

    methods (Test)
        function morrisLecarExportsInLightAndDark(testCase)
            m = phasecont.Model.fromSource(string(fileread( ...
                fullfile(testCase.Root, "toolbox", "examples", "morris_lecar.ode"))));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            testCase.assumeTrue(isprop(st.Figure, "Theme"), "Figure.Theme needs R2025a or later");
            st.Plane.setParameter("I", 0);
            st.Plane.selectPoint(1);
            r = st.Runner;
            r.setBounds([0 150]);
            r.setSteps(400);
            r.setMore("Hmax = 2, H0 = 0.5");
            r.start();
            testCase.assertTrue(r.waitRun(60));
            testCase.assertNotEmpty(findobj(st.Figure, "-regexp", "Tag", "^pc-diagram-(stable|unstable)$"));
            for theme = ["light" "dark"]
                st.setTheme(theme);
                for sz = [1100 700; 1440 860]'
                    st.Figure.Position = [20 20 sz(1) sz(2)];
                    st.applyLayout();
                    st.show("Plane");
                    drawnow;
                    pause(1);
                    file = fullfile(testCase.Shots, sprintf("studio_%s_%d.png", theme, sz(1)));
                    if isfile(file)
                        delete(file);
                    end
                    try
                        exportapp(st.Figure, file);
                    catch err
                        if err.identifier == "MATLAB:print:HeadlessFigureUnsupported"
                            testCase.assumeFail("exportapp needs a display: " + err.message);
                        end
                        rethrow(err);
                    end
                    label = sprintf("%s %dx%d", theme, sz(1), sz(2));
                    testCase.verifyTrue(isfile(file), label);
                    info = dir(file);
                    testCase.verifyGreaterThan(info.bytes, 20000, label);
                    img = imread(file);
                    % A screen smaller than the window makes the window
                    % smaller, while Figure.Position keeps the size asked
                    % for (a 2000x900 window on a 1440x900 screen exports
                    % at a ratio of 1.64), so the shape is checked only
                    % where the screen holds the window.
                    screen = get(groot, "ScreenSize");
                    if screen(3) >= sz(1) && screen(4) >= sz(2)
                        testCase.verifyEqual(size(img, 2) / size(img, 1), sz(1) / sz(2), "RelTol", 0.05, ...
                            sprintf("%s: the image has the shape of the window (screen %gx%g, image %dx%d)", ...
                            label, screen(3), screen(4), size(img, 2), size(img, 1)));
                    else
                        testCase.log(1, sprintf("%s: the %gx%g screen is smaller than the window, shape not checked", ...
                            label, screen(3), screen(4)));
                    end
                    testCase.verifyGreaterThan(numel(unique(reshape(img, [], size(img, 3)), "rows")), 16, label);
                    testCase.verifyNotEmpty(allchild(st.Plane.Axes), label + ": the plane axes is empty");
                    dax = findobj(st.Panels.Diagram, "Type", "axes");
                    testCase.verifyNotEmpty(allchild(dax(1)), label + ": the diagram axes is empty");
                end
            end
        end
    end
end
