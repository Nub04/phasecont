function varargout = call(varargin)
% Calls the pckern MEX file that sits in the private folder next to this file.
% A private function outranks the current folder, so a file named pckern there
% does not run in its place. Where no private copy exists (a repo checkout, a
% test build) the name resolves on the MATLAB path as before. Called only by
% phasecont.internal.gateway.
[varargout{1:nargout}] = pckern(varargin{:});
end
