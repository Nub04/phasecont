function bin = testGateway(testCase, root, productionBin)
% Compile the instrumented gateway only in a test-owned temporary folder.
%
% The hook gateway is built with mex, so every use needs a selected C
% compiler. The assumption below skips the test (or the whole class, when
% this runs in a class setup) on a machine that has none, as AotTest does.
%
% On Linux and macOS the production library is copied next to the hook
% gateway, so the hook gateway loads a second copy of the engine, with its
% own handle registry and statics, next to the one that earlier tests of the
% session loaded. On Windows the hook gateway reuses the loaded DLL through
% PHASECONT_TEST_LIBRARY instead. The two platforms therefore test different
% arrangements.
testCase.assumeNotEmpty(mex.getCompilerConfigurations("C", "Selected"), ...
    "no mex C compiler is selected (run mex -setup C)");
folder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
bin = string(folder.Folder);
if ispc
    library = "pckern.dll";
elseif ismac
    library = "libpckern.dylib";
else
    library = "libpckern.so";
end
if ispc
    testCase.addTeardown(@setenv, 'PHASECONT_TEST_LIBRARY', getenv('PHASECONT_TEST_LIBRARY'));
    setenv('PHASECONT_TEST_LIBRARY', fullfile(productionBin, library));
else
    copyfile(fullfile(productionBin, library), bin);
end
args = {"-R2018a", "-DPC_TEST_HOOKS", "-I" + fullfile(root,"crates","pc-ffi","include"), ...
    "-outdir", char(bin), "-output", "pckern", fullfile(root,"mex","pckern_gateway.c")};
if isunix && ~ismac
    args{end+1} = "-ldl";
end
mex(args{:});
clear pckern
testCase.applyFixture(matlab.unittest.fixtures.PathFixture(char(bin)));
testCase.addTeardown(@unloadGateway);
end

function unloadGateway()
clear pckern
end
