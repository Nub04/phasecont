function waitForPlaced(varargin)
%WAITFORPLACED Wait until a window has laid out the given controls.
%   waitForPlaced(c1, c2, ...) returns when no control has the position it
%   was made with and all positions have stood still for four looks. A
%   hidden window on a slow machine reports the made position until its
%   layout has run, so two equal reads are not enough there.
%
%   The function asserts nothing. After 90 s it returns, and the checks of
%   the caller then see what is there. Pass only controls of the tab that is
%   shown, and only controls that a grid layout places: a control of another
%   tab is never laid out, and one without a grid keeps its made position.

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
while stood < 4 && toc(clock) < 90
    pause(0.1);
    drawnow;
    now_ = zeros(numel(controls), 4);
    placed = true;
    for k = 1:numel(controls)
        now_(k, :) = getpixelposition(controls{k});
        placed = placed && ~isequal(now_(k, :), madePosition(controls{k}));
    end
    stood = (stood + 1) * (placed && isequal(now_, last));
    last = now_;
end
if stood < 4
    fprintf("waitForPlaced: the layout did not come to rest in 90 s\n");
end
end

function p = madePosition(control)
% The position that a control of this kind has before any layout.
switch class(control)
    case "matlab.ui.control.Button"
        p = [100 100 100 22];
    case "matlab.ui.control.Label"
        p = [100 100 31 22];
    case {"matlab.ui.control.DropDown", "matlab.ui.control.EditField", ...
            "matlab.ui.control.NumericEditField"}
        p = [100 100 100 22];
    case "matlab.ui.control.Table"
        p = [20 20 300 300];
    case "matlab.ui.container.GridLayout"
        p = [1 1 100 100];
    case "matlab.ui.container.TabGroup"
        p = [20 20 250 210];
    case "matlab.ui.container.Panel"
        p = [20 20 260 221];
    case "matlab.ui.control.UIAxes"
        p = [10 10 400 300];
    otherwise
        p = [];
end
end
