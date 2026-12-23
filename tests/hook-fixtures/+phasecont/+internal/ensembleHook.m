function f = ensembleHook(varargin)
%ENSEMBLEHOOK Test hook for the devices and the engine start of an ensemble.
%   F = phasecont.internal.ensembleHook() returns the stored struct (empty by
%   default). phasecont.internal.ensembleHook(F) stores F, and
%   phasecont.internal.ensembleHook([]) clears it. It is not a public option.
persistent hook
if nargin > 0
    hook = varargin{1};
end
if nargout > 0 || nargin == 0
    f = hook;
end
end
