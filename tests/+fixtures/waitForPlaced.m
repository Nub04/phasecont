function waitForPlaced(varargin)
%WAITFORPLACED Wait until a window has laid out the given controls.
%   waitForPlaced(c1, c2, ...) returns when no control has the position it
%   was made with and all positions have stood still for four looks. A
%   hidden window on a slow machine reports the made position until its
%   layout has run, so two equal reads are not enough there. Axes count as
%   laid out from 100 by 100 pixels, the least size that the app believes.
%
%   After 90 s it raises phasecont:test:notLaidOut, so that a window that is
%   never laid out ends its test at the first control. Pass only controls of
%   a tab that is shown, and only controls that a grid layout places: a
%   control without a grid keeps its made position.

controls = [];
for k = 1:nargin
    group = varargin{k};
    for j = 1:numel(group)
        controls = [controls {group(j)}]; %#ok<AGROW>
    end
end
last = [];
stood = 0;
clock = tic;
while stood < 4
    pause(0.1);
    drawnow;
    now_ = zeros(numel(controls), 4);
    placed = true;
    for k = 1:numel(controls)
        now_(k, :) = getpixelposition(controls{k});
        placed = placed && isPlaced(controls{k}, now_(k, :));
    end
    stood = (stood + 1) * (placed && isequal(now_, last));
    last = now_;
    if stood < 4 && toc(clock) >= 90
        error("phasecont:test:notLaidOut", ...
            "The window was not laid out in 90 s: %s", ...
            join(cellfun(@(c, k) string(class(c)) + " " + mat2str(round(now_(k, :))), ...
            controls, num2cell(1:numel(controls))), "; "));
    end
end
end

function tf = isPlaced(control, p)
% P is not the position that a control of this kind has before any layout.
switch class(control)
    case {"matlab.ui.control.Button", "matlab.ui.control.StateButton", ...
            "matlab.ui.control.DropDown", "matlab.ui.control.EditField", ...
            "matlab.ui.control.NumericEditField"}
        made = [100 100 100 22];
    case "matlab.ui.control.Label"
        made = [100 100 31 22];
    case "matlab.ui.control.Table"
        made = [20 20 300 300];
    case "matlab.ui.container.GridLayout"
        made = [1 1 100 100];
    case "matlab.ui.container.TabGroup"
        made = [20 20 250 210];
    case "matlab.ui.container.Panel"
        made = [20 20 260 221];
    case "matlab.ui.control.UIAxes"
        made = [10 10 400 300];
        if any(p(3:4) < 100)
            tf = false;
            return
        end
    otherwise
        error("phasecont:test:notLaidOut", ...
            "waitForPlaced does not know the made position of a %s.", class(control));
end
tf = ~isequal(p, made);
end
