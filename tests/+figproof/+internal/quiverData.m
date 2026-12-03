function A = quiverData(app, name)
% QUIVERDATA One property of the direction field a PhasePlane draws.
%   A = figproof.internal.quiverData(APP, NAME) returns the XData, YData,
%   UData or VData (NAME is "X", "Y", "U" or "V") of the first quiver
%   tagged pc-field on APP.Axes.
h = findall(app.Axes, "Tag", "pc-field");
A = h(1).(name + "Data");
end
