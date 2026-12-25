classdef StudioPlaneCheckTest < matlab.unittest.TestCase
    % Cases of the phase plane of phasecont.app.Studio that are left when
    % the actions come in another order, or when the sizes of a model are
    % far from 1. The windows are hidden.

    methods (Test)

        function aRefusedLeaveOfTheZViewLeavesTheNullclinesOff(testCase)
            [st, p] = testCase.open(["x'=y" "y'=-x" "z'=-z" "init x=1,y=0,z=1"]);
            p.showNullclines(true);
            testCase.pickZ(st, "z");
            p.setCoordinates("cylindrical");
            testCase.pickZ(st, "(none)");
            testCase.assertEqual(p.ZIndex, 3, "cylindrical coordinates keep the z axis");
            file = [tempname '.pcsession.json'];
            testCase.addTeardown(@() delete(file));
            p.saveSession(file);
            testCase.verifyFalse(contains(string(fileread(file)), """nullclines"""));
            p.setCoordinates("euclidean");
            testCase.pickZ(st, "(none)");
            button = findobj(st.Figure, "Tag", "pc-btn-nullclines");
            testCase.verifyTrue(logical(button.Value), "they come back with the 2D view");
        end

    end

    methods (Access = private)

        function [st, p] = open(testCase, lines)
            m = phasecont.Model.fromSource(join([lines "done" ""], newline));
            testCase.addTeardown(@() delete(m));
            st = phasecont.app.Studio("Visible", "off", "Model", m);
            testCase.addTeardown(@() delete(st));
            p = st.Plane;
        end

        function pickZ(~, st, name)
            list = findobj(st.Figure, "Tag", "pc-z-axis");
            list.Value = char(name);
            list.ValueChangedFcn(list, struct());
        end

        function press(~, p, kind)
            p.Figure.SelectionType = char(kind);
            p.Axes.ButtonDownFcn(p.Axes, struct());
        end

    end
end
