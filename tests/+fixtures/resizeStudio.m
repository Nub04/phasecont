function seconds = resizeStudio(st, w, h)
%RESIZESTUDIO Give a Studio window W by H pixels and wait for its layout.
%   resizeStudio(st, w, h) sets the size, lays the window out and returns
%   when the window has the size and its controls have stood still for half a
%   second. A hidden window calls no SizeChangedFcn, can report its old size
%   again after the new one was asked for, and on a slow machine places its
%   controls one after the other, seconds after the resize. So
%
%   - the size is asked for again when the window has another one. After 5 s
%     the size that the window has counts, as on a small screen;
%   - the layout is not done while the outer grid has another size than the
%     window, for 60 s at most, or for 10 s when the window is about as large
%     as the screen, where MATLAB cuts the grid;
%   - it is not done either while a shown button or list ends right of the
%     window, for 10 s at most, as a very small window can cut one.
%
%   SECONDS is how long it waited. The checks of the test say what is wrong
%   when a layout never comes.

fig = st.Figure;
at = fig.Position(1:2);
want = [w h];
fig.Position = [at want];
st.applyLayout();
screen = get(groot, "ScreenSize");
clock = tic;
asked = tic;
laid = true;
still = 0;
last = [];
while still < 5
    pause(0.1);
    drawnow;
    if ~isequal(fig.Position(3:4), want)
        laid = false;
        still = 0;
        if toc(clock) > 5
            want = fig.Position(3:4);
        elseif toc(asked) > 2
            fig.Position = [at want];
            asked = tic;
        end
        continue
    end
    if ~laid
        st.applyLayout();
        laid = true;
        last = [];
    end
    c = controlsOf(fig);
    p = cell2mat(get(c, {'Position'}));
    still = (still + 1) * isequal(p, last);
    last = p;
    limit = 60;
    if any(want > screen(3:4) - 100)
        limit = 10;
    end
    waited = toc(clock);
    if still >= 5 && ((waited < limit && ~isequal(rootSize(fig), want)) ...
            || (waited < 10 && anyBeyond(c, want(1))))
        still = 4;
    end
    if waited > 90
        break
    end
end
seconds = toc(clock);
end

function c = controlsOf(fig)
c = [];
for type = ["uibutton" "uistatebutton" "uidropdown" "uicheckbox" "uieditfield" ...
        "uinumericeditfield" "uislider" "uitable" "uitabgroup" "uigridlayout"]
    c = [c; findall(fig, "Type", type)]; %#ok<AGROW>
end
end

function s = rootSize(fig)
g = findall(fig, "Type", "uigridlayout");
g = g(arrayfun(@(x) x.Parent == fig, g));
s = g(1).Position(3:4);
end

function tf = anyBeyond(c, w)
% Whether a shown button or list ends right of the window.
tf = false;
for k = 1:numel(c)
    if any(c(k).Type == ["uibutton" "uistatebutton" "uidropdown"]) && isShown(c(k))
        p = getpixelposition(c(k), true);
        if p(1) + p(3) > w + 1
            tf = true;
            return
        end
    end
end
end

function tf = isShown(c)
tf = true;
while tf && ~isa(c, "matlab.ui.Figure")
    if isa(c, "matlab.ui.container.Tab")
        tf = c.Parent.SelectedTab == c;
    elseif isprop(c, "Visible")
        tf = logical(c.Visible);
    end
    c = c.Parent;
end
end
