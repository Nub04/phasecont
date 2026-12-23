function f = ensembleHook()
%ENSEMBLEHOOK Test seam of Backend = "auto". Internal.
%   F = phasecont.internal.ensembleHook() returns [] in the toolbox. A test
%   puts its own version on the path, which returns a struct with the fields
%   Devices (a table like phasecont.gpuDevices), Order (as
%   phasecont.internal.autoBackendOrder returns) and Start (a function
%   F(M, JOB, X0, P) used in place of phasecont.internal.Ens), so that a test
%   can make a device fail on a machine that has none.
f = [];
end
