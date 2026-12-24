function out = sessionMark(value)
%SESSIONMARK Tell an object made in this MATLAB session from a loaded one.
%   MARK = phasecont.internal.sessionMark() is the mark that a constructor
%   keeps in its object. TF = phasecont.internal.sessionMark(VALUE) is true
%   when VALUE is that mark.
%
%   A MAT-file can give every property of a saved object any value, private
%   and Transient ones too, so a destructor cannot trust what it finds: the
%   text of a file name where an object belongs would make delete remove
%   that file. The mark is a handle that lives only in this session, which
%   no file can hold. An object without it leaves everything alone when it
%   is deleted.
% A plain handle: containers.Map would not do, since an empty one is isempty
% and not isscalar.
mark = getappdata(0, "phasecontSessionMark");
if isempty(mark)
    mark = event.EventData();
    setappdata(0, "phasecontSessionMark", mark);
end
if nargin == 0
    out = mark;
else
    out = strcmp(class(value), 'event.EventData') && isscalar(value) && value == mark; %#ok<STISA> the class itself
end
end
