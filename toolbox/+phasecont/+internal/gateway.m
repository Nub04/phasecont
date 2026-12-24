function varargout = gateway(varargin)
% Calls the PhaseCont engine MEX file. Every toolbox file calls the engine
% through this function and never by the bare name pckern.
%
%   [out1, out2, ...] = phasecont.internal.gateway(command, args...)
%
% The installed package keeps pckern.<mexext> and its library in a private
% folder of the package for this platform (+gw<arch>/private). By MATLAB's
% documented precedence, private functions come before the current folder, so
% a pckern file planted in the current folder cannot run in its place (the
% package test checks the layout; cleanInstallCheck plants a file). This does
% not stop a planted +phasecont package folder, which can replace this file
% (see SECURITY.md).
persistent target
if isempty(target)
    switch computer("arch")
        case "win64"
            target = @phasecont.internal.gwwin64.call;
        case "glnxa64"
            target = @phasecont.internal.gwglnxa64.call;
        case "maca64"
            target = @phasecont.internal.gwmaca64.call;
        case "maci64"
            target = @phasecont.internal.gwmaci64.call;
        otherwise
            error("phasecont:engine:load", "PhaseCont has no engine for %s.", computer("arch"));
    end
    if ~phasecont.internal.hasGateway()
        % Checked once: a damaged install gives every caller this error.
        target = [];
        error("phasecont:engine:load", ...
            "The PhaseCont engine (pckern.%s) was not found. Reinstall the toolbox.", ...
            mexext);
    end
end
[varargout{1:nargout}] = target(varargin{:});
end
