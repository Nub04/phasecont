function varargout = gateway(varargin)
% Calls the PhaseCont engine MEX file. Every toolbox file calls the engine
% through this function and never by the bare name pckern.
%
%   [out1, out2, ...] = phasecont.internal.gateway(command, args...)
%
% The installed package keeps pckern.<mexext> and its library in a private
% folder of the package for this platform (+gw<arch>/private). MATLAB looks at
% private functions before object functions and before the current folder, so
% a pckern file planted in the current folder, or an @class/pckern method,
% cannot run in its place. This does not stop a planted +phasecont package
% folder, which can replace this file (see SECURITY.md).
switch computer("arch")
    case "win64"
        [varargout{1:nargout}] = phasecont.internal.gwwin64.call(varargin{:});
    case "glnxa64"
        [varargout{1:nargout}] = phasecont.internal.gwglnxa64.call(varargin{:});
    case "maca64"
        [varargout{1:nargout}] = phasecont.internal.gwmaca64.call(varargin{:});
    case "maci64"
        [varargout{1:nargout}] = phasecont.internal.gwmaci64.call(varargin{:});
    otherwise
        error("phasecont:engine:load", "PhaseCont has no engine for %s.", computer("arch"));
end
end
