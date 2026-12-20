function f = prepareEnsemble(varargin)
%PREPAREENSEMBLE Switch ensemble into the mode phasecont.Run.ensemble uses. Internal.
%   F = phasecont.internal.prepareEnsemble() returns true while the mode is
%   on (false by default). phasecont.internal.prepareEnsemble(TF) sets it.
%   While it is on, phasecont.ensemble checks its options, starts the engine
%   run and returns a job struct (Ens, Finish, RunError) instead of polling
%   it. Run.ensemble turns it on for that call and off again through
%   onCleanup. It is not a public option.
persistent on
if isempty(on)
    on = false;
end
if nargin > 0
    on = logical(varargin{1});
end
if nargout > 0 || nargin == 0
    f = on;
end
end
