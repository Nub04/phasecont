function fig = phasePortrait(m, options)
%PHASEPORTRAIT A phase portrait of a model in one call.
%   FIG = phasecont.phasePortrait(M) draws the direction field, the
%   nullclines and the equilibria of the model M in a new figure and
%   returns it. The figure is a plain figure with plain axes: title,
%   xlim, hold on and exportgraphics work on it. No window of PhaseCont
%   stays open.
%
%   FIG = phasecont.phasePortrait(M, Window=[XLO XHI YLO YHI], ...
%       Start=[X1 Y1; X2 Y2], T=T) also draws one run from each row of
%   Start, over the time T, forward.
%
%   Name-value options
%     Window  the part of the plane to draw, [xlo xhi ylo yhi] with
%             xlo < xhi and ylo < yhi. Without it the window is @ xlo to
%             @ yhi of the file; an axis with no range in the file starts at
%             the initial value +/- max(1, |x|) and takes in the runs and
%             equilibria by the rule of the phase-plane window's opening
%             picture. The axes show it.
%     Start   one start point per row, in the two variables on the axes
%             (@ xp and @ yp of the file, else the first two). A model with
%             one variable takes a vector of start values.
%     T       length of each run, a positive number, or on a map the number
%             of iterates. There is no default: Start needs T.
%
%   What is drawn
%     ODE with 2 variables   field, nullclines, equilibria, runs
%     ODE with 3 or more     the plane of the two variables on the axes; the
%                            other variables are held at their initial
%                            values in the field, the nullclines and at each
%                            start, and the title says at which values
%     ODE with 1 variable    the phase line: x' against x
%     map with 2 or more     nullclines, fixed points, iterates (a map has
%                            no direction field)
%     map with 1 variable    the cobweb plot
%     model that uses t      the runs only, so Start and T are needed; with
%                            one variable there is no phase line: use
%                            phasecont.simulate and plot
%   The equilibria that are marked are those of the whole model. With 3 or
%   more variables they need not lie where the drawn nullclines cross.
%
%   A delay model has no phase portrait here.
%
%   Other parameter values go through the model, for example
%   phasecont.phasePortrait(m.withParams(struct(c = 0.5))).
%
%   A run that stops before T warns phasecont:portrait:stoppedEarly, and a
%   search for equilibria that fails warns phasecont:portrait:noEquilibria.
%
%   Example
%     m = phasecont.Model.fromEquations(["x' = y" "y' = -sin(x) - 0.2*y"], ...
%         Init = struct(x = 2, y = 0));
%     fig = phasecont.phasePortrait(m, Window = [-4 4 -3 3], ...
%         Start = [2 0; -3 2], T = 30);
%
%   See also phasecont.app.PhasePlane, phasecont.cobweb, phasecont.simulate.
arguments
    m
    options.Window = []
    options.Start = []
    options.T = []
end
if ~(isa(m, "phasecont.Model") && isscalar(m) && isvalid(m))
    fail("badModel", "phasePortrait takes a phasecont.Model, for example " ...
        + "phasecont.phasePortrait(phasecont.Model(""file.ode"")).");
end
if m.IsDelay
    fail("delayModel", "This model has delay terms, and phasePortrait draws " ...
        + "ODE models and maps.");
end
window = options.Window;
if ~isempty(window)
    if ~(isnumeric(window) && isreal(window) && numel(window) == 4 ...
            && isvector(window) && all(isfinite(window)))
        fail("badWindow", "Window is [xlo xhi ylo yhi], four finite numbers.");
    end
    window = double(window(:)).';
    if ~(window(1) < window(2) && window(3) < window(4))
        fail("badWindow", "Window is [xlo xhi ylo yhi] with xlo < xhi and ylo < yhi.");
    end
end
start = options.Start;
T = options.T;
if ~isempty(start)
    if isempty(T)
        what = "the length of the runs, for example T = 20";
        if m.IsMap
            what = "the number of iterates, for example T = 100";
        end
        fail("missingT", "Start needs T = " + what + ".");
    end
elseif ~isempty(T)
    fail("badOption", "T is the length of the runs from Start: give Start, " ...
        + "one row per run, or leave T out.");
end
if ~isempty(T)
    ok = isnumeric(T) && isreal(T) && isscalar(T) && isfinite(T) && T > 0;
    if m.IsMap && ~(ok && T == round(T) && T <= 1e6)
        fail("badT", "On a map T is the number of iterates, a whole number " ...
            + "from 1 to 1000000.");
    elseif ~ok
        fail("badT", "T must be a positive finite number.");
    end
    T = double(T);
end
if ~m.Autonomous && ~m.IsMap && isscalar(m.Variables)
    fail("oneVariableUsesT", "A model with one variable that uses t has no " ...
        + "phase line. Draw " + m.Variables + " against t with " ...
        + "phasecont.simulate and plot, for example tr = phasecont.simulate(" ...
        + "m, x0, 20); plot(tr.T, tr.X).");
end
if isempty(start) && ~m.Autonomous && ~m.IsMap
    fail("missingStart", "The model uses t, so it has no field, nullclines " ...
        + "or equilibria: give Start and T to draw runs.");
end

app = phasecont.app.PhasePlane(m, Visible = "off");
closeApp = onCleanup(@() delete(app));
oneState = isscalar(m.Variables);
if oneState
    plotted = 1;
else
    plotted = [app.XIndex app.YIndex];
end
if ~isempty(start)
    start = startRows(start, m.Variables(plotted));
end
if ~isempty(window)
    app.setWindow(window);
end
if m.Autonomous && ~oneState
    if ~m.IsMap
        app.showField(true);
    end
    app.showNullclines(true);
end
% Read before the runs, which write the status line again.
failed = extractAfter(app.Status, "Equilibrium search failed: ");
stopped = strings(1, 0);
if ~isempty(start)
    app.setT(T);
    for k = 1:size(start, 1)
        % On the phase line and in the cobweb view the second number is
        % not used.
        tr = app.addTrajectory(start(k, 1), start(k, end));
        for r = tr
            if r.Stop ~= "End" && ~isempty(r.T)
                stopped(end+1) = sprintf("the run from row %d of Start stopped at %s = %.4g (%s)", ...
                    k, stepName(m), r.T(end), r.Stop); %#ok<AGROW>
            end
        end
    end
end
if isempty(window)
    app.fitOpening();
end
note = otherVariables(m, app.Slice, plotted);

fig = app.plainCopy();
try
    ax = findobj(fig, "Type", "axes");
    if ~isempty(note)
        ax.Title.String = [cellstr(ax.Title.String); cellstr(note)];
    end
    fig.Name = "PhaseCont phase portrait";
    fig.Tag = "pc-phase-portrait";
    fig.Visible = get(groot, "DefaultFigureVisible");
catch err
    delete(fig);
    rethrow(err);
end
clear closeApp
if ~isempty(stopped)
    warning("phasecont:portrait:stoppedEarly", "%s", ...
        phasecont.internal.displayText(strjoin(stopped, "; ") + "."));
end
if ~ismissing(failed)
    warning("phasecont:portrait:noEquilibria", "The equilibria are not " ...
        + "marked, since the search failed: %s", ...
        phasecont.internal.displayText(failed));
end
if nargout == 0
    clear fig
end
end

function fail(kind, message)
error("phasecont:portrait:" + kind, "%s", phasecont.internal.displayText(message));
end

function start = startRows(start, names)
% The rows of Start: one column per plotted variable.
n = numel(names);
ok = isnumeric(start) && isreal(start) && ismatrix(start);
if ok && n == 1
    ok = isvector(start);
    start = start(:);
elseif ok
    ok = size(start, 2) == n;
end
if ~ok
    if n == 1
        fail("badStart", "Start is a vector of values of " + names ...
            + ", one per run.");
    end
    fail("badStart", "Start has one row per run and one column per " ...
        + "variable on the axes (" + strjoin(names, " ") + "), for example " ...
        + "Start = [1 0; -1 0].");
end
if ~all(isfinite(start), "all")
    fail("badStart", "Start must hold finite numbers.");
end
start = double(start);
end

function name = stepName(m)
name = "t";
if m.IsMap
    name = "n";
end
end

function text = otherVariables(m, slice, plotted)
% The title lines that say what is held when not every variable is on an
% axis, and that a model uses t. No line is too long for the figure.
text = strings(0, 1);
off = setdiff(1:numel(m.Variables), plotted, "stable");
if ~isempty(off)
    held = phasecont.internal.shortList( ...
        m.Variables(off) + " = " + compose("%.4g", slice(off)).');
    plane = "Plane of " + strjoin(m.Variables(plotted), ", ");
    if strlength(plane) + strlength(held) <= 80
        text = plane + "; " + held;
    else
        text = [plane; "with " + held];
    end
    text(end+1, 1) = "held at the initial values, at each start and in the field and nullclines";
end
if ~m.Autonomous
    text(end+1, 1) = "The model uses t: runs from t = 0, no field or nullclines";
end
end
