function bin = testGateway(testCase, root, productionBin)
% Compile the instrumented gateway only in a test-owned temporary folder.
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
