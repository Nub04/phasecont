function rethin(h)
% RETHIN The CreateFcn of a thinned line: listen to its axes again.
%
%   phasecont.internal.rethin(H) does nothing while the line H has its
%   listener, so a copy of a line stays as it was copied. A line opened from
%   a saved figure has none; it is drawn through drawThin again from all of
%   its rows.
%
%   Internal use.

if ~isappdata(h, "PhaseContListener") || ~isappdata(h, "PhaseContFull")
    return
end
keeper = getappdata(h, "PhaseContListener");
if isa(keeper, "phasecont.internal.ThinKeeper") && isempty(keeper.Listener)
    full = getappdata(h, "PhaseContFull");
    phasecont.internal.drawThin(h, full{:});
end
end
