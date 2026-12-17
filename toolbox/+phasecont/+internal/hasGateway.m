function tf = hasGateway()
% True when the pckern MEX file can be found: in the private folder of the
% installed package for this platform, or on the MATLAB path (a repo checkout).
here = fileparts(mfilename("fullpath"));
private = fullfile(here, "+gw" + computer("arch"), "private", "pckern." + mexext);
tf = isfile(private) || exist("pckern", "file") == 3;
end
