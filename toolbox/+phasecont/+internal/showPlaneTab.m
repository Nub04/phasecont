function showPlaneTab(plane)
% SHOWPLANETAB Show the tab of the axes of a plane, as a click on it does.
%
%   phasecont.internal.showPlaneTab(PLANE) selects the tab that holds
%   PLANE.Axes and calls the callback of the tab group, which setting the
%   tab in code does not do. The Ensemble and Fit panels use it for a model
%   with one variable, whose window opens on the Time tab while their marks
%   are drawn on the phase line.
%
%   Internal use.

tab = ancestor(plane.Axes, "uitab");
if isempty(tab) || tab.Parent.SelectedTab == tab
    return
end
tabs = tab.Parent;
old = tabs.SelectedTab;
tabs.SelectedTab = tab;
changed = tabs.SelectionChangedFcn;
if ~isempty(changed)
    changed(tabs, struct("OldValue", old, "NewValue", tab));
end
end
