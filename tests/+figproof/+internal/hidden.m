function out = hidden(fn)
% HIDDEN Call FN on the axes of an invisible figure, then delete the figure.
%   OUT = figproof.internal.hidden(FN) returns FN(AX). The figure is deleted
%   when the call returns or throws, so no window is left open.
fig = figure(Visible = "off");
cleanup = onCleanup(@() delete(fig)); %#ok<NASGU>
out = fn(axes(fig));
end
