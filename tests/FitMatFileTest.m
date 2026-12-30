classdef FitMatFileTest < matlab.unittest.TestCase
    % The Fit panel gives load only the names that the bytes of a .mat file
    % show to be plain real numbers. The hand-made files follow the
    % published MAT-file format of level 5 and level 4.

    properties (Constant)
        Ran = "pcFitMatRan"
    end

    properties
        Folder
    end

    methods (TestClassSetup)
        function addToolbox(testCase)
            root = fileparts(fileparts(mfilename("fullpath")));
            testCase.applyFixture( ...
                matlab.unittest.fixtures.PathFixture(fullfile(root, "toolbox")));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fileparts(mfilename("fullpath"))));
            testCase.applyFixture(fixtures.BinFixture);
        end

        function writeObjectClass(testCase)
            % A class of the person who made the file, with code that runs
            % when an object of it is loaded.
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            writelines(["classdef PcFitMatObject < handle"; "properties"; "A = 1"; "end"; ...
                "methods (Static)"; "function obj = loadobj(obj)"; ...
                "setappdata(0, '" + testCase.Ran + "', 'loadobj')"; "end"; "end"; "end"], ...
                fullfile(f.Folder, "PcFitMatObject.m"));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(f.Folder));
        end
    end

    methods (TestMethodSetup)
        function makeFolder(testCase)
            f = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            testCase.Folder = string(f.Folder);
            testCase.forget();
            testCase.addTeardown(@() testCase.forget());
            testCase.addTeardown(@() close("all", "force"));
        end
    end

    methods
        function forget(testCase)
            if isappdata(0, testCase.Ran)
                rmappdata(0, testCase.Ran);
            end
        end

        function verifyNothingRan(testCase, what)
            drawnow
            ran = "";
            if isappdata(0, testCase.Ran)
                ran = string(getappdata(0, testCase.Ran));
            end
            testCase.verifyEqual(ran, "", what);
        end

        function file = put(testCase, name, bytes)
            file = testCase.Folder + "/" + name;
            fid = fopen(file, "w");
            fwrite(fid, uint8(bytes));
            fclose(fid);
        end

        function file = withCode(testCase, version, varargin)
            % A file with the matrix D, a figure, a table, an object of a
            % class with loadobj, a function handle, text, a struct and a
            % cell. VARARGIN goes to save too.
            D = [0 1; 1 2; 2 4];
            g = figure(Visible = "off");
            g.CreateFcn = "setappdata(0, '" + testCase.Ran + "', 'figure')";
            T = table([1; 2]);
            o = PcFitMatObject;
            note = "text";
            s = struct("o", PcFitMatObject);
            c = {PcFitMatObject, g};
            h = @() g;
            file = testCase.Folder + "/code" + erase(version, "-v") + numel(varargin) + ".mat";
            save(file, "D", "g", "T", "o", "note", "s", "c", "h", version, varargin{:});
            delete(g);
            clear o s c h
            drawnow
            testCase.forget();
        end

        function verifySameAsLoad(testCase, value, version)
            file = testCase.Folder + "/same.mat";
            D = value;
            other = 'text';
            save(file, "D", "other", version);
            want = load(file, "D");
            got = phasecont.app.FitPanel.loadData(file);
            what = class(value) + " " + mat2str(size(value)) + " " + version;
            testCase.assertEqual(string(fieldnames(got)), "D", what);
            testCase.verifyClass(got.D, class(want.D), what);
            testCase.verifySize(got.D, size(want.D), what);
            testCase.verifyEqual(typecast(full(got.D(:)), "uint8"), ...
                typecast(full(want.D(:)), "uint8"), what);
        end

        function verifyRefused(testCase, file, part)
            try
                phasecont.app.FitPanel.readData(file);
                testCase.verifyFail("the file was read: " + file);
            catch err
                testCase.verifyEqual(string(err.identifier), "phasecont:app:badOption", ...
                    string(err.message));
                testCase.verifySubstring(string(err.message), part);
            end
        end
    end

    methods (Test)
        function everyNumberClassHasTheBitsOfLoad(testCase)
            classes = ["double" "single" "int8" "uint8" "int16" "uint16" ...
                "int32" "uint32" "int64" "uint64"];
            for version = ["-v7" "-v6" "-v7.3"]
                for c = classes
                    data = cast([0 1 2; 3 4 100], c);
                    testCase.verifySameAsLoad(data, version);
                    testCase.verifySameAsLoad(data(1, :), version);
                    testCase.verifySameAsLoad(data(:, 1), version);
                    testCase.verifySameAsLoad(zeros(0, 3, c), version);
                end
                for c = ["double" "single"]
                    testCase.verifySameAsLoad(cast([NaN Inf; -Inf -0], c), version);
                end
                testCase.verifySameAsLoad([], version);
            end
        end

        function largeAndRepeatingDataHaveTheBitsOfLoad(testCase)
            % The compressor of MATLAB uses its three kinds of blocks.
            rng(3);
            for version = ["-v7" "-v6" "-v7.3"]
                testCase.verifySameAsLoad(rand(1000, 5), version);
                testCase.verifySameAsLoad(zeros(5000, 2), version);
                testCase.verifySameAsLoad(repmat([1 2 3], 700, 1), version);
                testCase.verifySameAsLoad(uint8(randi(3, 3, 3, 3)), version);
            end
        end

        function namesOfEveryLengthAreFound(testCase)
            file = testCase.Folder + "/names.mat";
            for version = ["-v7" "-v6" "-v7.3"]
                for n = [1 2 4 5 8 9 31 63]
                    name = char("a" + string(repmat('b', 1, n - 1)));
                    s = struct(name, [1 2; 3 4]);
                    save(file, "-struct", "s", version);
                    got = phasecont.app.FitPanel.loadData(file);
                    testCase.verifyEqual(string(fieldnames(got)), string(name), version + " " + n);
                end
            end
        end

        function nothingBesideTheNumbersRuns(testCase)
            % The figure, the objects and the function handle of an older
            % file are left out; its matrix is used.
            for version = ["-v7" "-v6"]
                file = testCase.withCode(version);
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyNothingRan(version);
                testCase.verifyEqual([t Y], [0 1; 1 2; 2 4], version);
                S = phasecont.app.FitPanel.loadData(file);
                testCase.verifyNothingRan(version);
                testCase.verifyEqual(string(fieldnames(S)), "D", version);
            end
        end

        function aVersion73FileGivesItsNumbersAndRunsNothing(testCase)
            for more = {{}, {"-nocompression"}}
                file = testCase.withCode("-v7.3", more{1}{:});
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyNothingRan("-v7.3");
                testCase.verifyEqual([t Y], [0 1; 1 2; 2 4]);
            end
        end

        function aTableIsRefusedByNameWithTheWayOut(testCase)
            D = table([0; 1], [1; 2]);
            file = testCase.Folder + "/table.mat";
            for version = ["-v7" "-v6" "-v7.3"]
                save(file, "D", version);
                testCase.verifyRefused(file, "D is a table");
                testCase.verifyRefused(file, "D = table2array(D)");
            end
        end

        function aTableAndTextBesideAMatrix(testCase)
            % What save data.mat leaves when the workspace also holds a
            % table and a string.
            T = table([0; 1], [1; 2]);
            s = "text";
            D = [5 6; 7 8];
            file = testCase.Folder + "/both.mat";
            for version = ["-v7" "-v6" "-v7.3"]
                save(file, "T", "s", "D", version);
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyEqual([t Y], D, version);
            end
        end

        function theCopyOfTheNumbersIsRemoved(testCase)
            % An older file with data of objects is loaded through a copy
            % that holds its numbers alone.
            copies = @() numel(dir(fullfile(tempdir, "*.pcfit.mat")));
            before = copies();
            T = table([1; 2]);
            D = [0 1; 1 2];
            file = testCase.Folder + "/copy.mat";
            save(file, "T", "D", "-v7");
            phasecont.app.FitPanel.readData(file);
            testCase.verifyEqual(copies(), before);
        end

        function aHandMadeFileThatNamesDataOfObjectsIsRead(testCase)
            x = matrix(6, 0, [2 2], 'D', 9, typecast([0 1 1 2], "uint8"));
            objects = matrix(9, 0, [1 8], '', 2, zeros(1, 8, "uint8"));
            for bytes = {x, packed(x)}
                file = testCase.put("named.mat", ...
                    [headerAt(256, 128 + numel(bytes{1})) bytes{1} objects]);
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyEqual([t Y], [0 1; 1 2]);
            end
        end

        function anObjectOrAFigureIsRefusedByName(testCase)
            file = testCase.Folder + "/object.mat";
            for version = ["-v7" "-v6" "-v7.3"]
                o = PcFitMatObject;
                save(file, "o", version);
                testCase.verifyRefused(file, "o is an object of the class PcFitMatObject");
                g = figure(Visible = "off");
                save(file, "g", version);
                delete(g);
                testCase.verifyRefused(file, "g is a figure");
                testCase.verifyNothingRan(version);
            end
        end

        function aSparseMatrixIsRefusedByNameWithTheWayOut(testCase)
            D = sparse([0 1; 1 2]);
            file = testCase.Folder + "/sparse.mat";
            for version = ["-v7" "-v6" "-v7.3" "-v4"]
                save(file, "D", version);
                testCase.verifyRefused(file, "D = full(D)");
            end
        end

        function aComplexMatrixKeepsItsMessage(testCase)
            D = [0 1i; 1 2];
            file = testCase.Folder + "/complex.mat";
            for version = ["-v7" "-v6" "-v7.3" "-v4"]
                save(file, "D", version);
                testCase.verifyRefused(file, "The data must be a real matrix");
            end
        end

        function textLogicalsAndStructsAreNoNumbers(testCase)
            a = 'abc'; b = true(2); c = struct("x", 1); d = {1}; e = int8(1) == 1;
            file = testCase.Folder + "/none.mat";
            for version = ["-v7" "-v6" "-v7.3"]
                save(file, "a", "b", "c", "d", "e", version);
                testCase.verifyRefused(file, "exactly one numeric variable");
                D = [0 1; 1 2];
                save(file, "a", "b", "c", "d", "e", "D", version);
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyEqual([t Y], D, version);
            end
        end

        function aVersion4FileIsRead(testCase)
            file = testCase.Folder + "/four.mat";
            D = [0 1; 1 NaN; 2 4]; note = 'text';
            save(file, "D", "note", "-v4");
            want = load(file, "D");
            got = phasecont.app.FitPanel.loadData(file);
            testCase.verifyEqual(string(fieldnames(got)), "D");
            testCase.verifyEqual(typecast(got.D(:), "uint8"), typecast(want.D(:), "uint8"));
        end

        function aBigEndianFileIsRead(testCase)
            file = testCase.put("be.mat", [header(256, "MI", true), ...
                matrix(6, 0, [2 2], 'D', 9, typecast(swapbytes([0 1 1 2]), "uint8"), true)]);
            [t, Y] = phasecont.app.FitPanel.readData(file);
            testCase.verifyEqual([t Y], [0 1; 1 2]);
        end

        function aHandMadeFileOfTheRightShapeIsRead(testCase)
            % The base of the broken files below.
            x = matrix(6, 0, [2 2], 'D', 9, typecast([0 1 1 2], "uint8"));
            for bytes = {x, packed(x)}
                file = testCase.put("good.mat", [header(256, "IM") bytes{1}]);
                [t, Y] = phasecont.app.FitPanel.readData(file);
                testCase.verifyEqual([t Y], [0 1; 1 2]);
            end
        end

        function aBrokenFileLoadsNothing(testCase)
            data = typecast([0 1 1 2], "uint8");
            x = matrix(6, 0, [2 2], 'D', 9, data);
            y = matrix(6, 0, [2 2], 'E', 9, data);
            h = header(256, "IM");
            longer = x;
            longer(5:8) = word(numel(x), false);
            wrongType = x;
            wrongType(1:4) = word(9, false);
            noFlags = x;
            noFlags(9:12) = word(5, false);
            nul = matrix(6, 0, [2 2], ['D' char(0) 'x'], 9, data);
            odd = matrix(6, 0, [2 2], 'g*', 9, data);
            cases = {
                "the name D is in it twice", [h x x]
                "longer than the file", [h longer]
                "longer than the file", [h x(1:end-8)]
                "it ends inside a variable", [h x y(1:4)]
                "not a variable", [h wrongType]
                "start with its flags", [h noFlags]
                "values of a variable are not numbers", [h matrix(6, 0, [2 2], 'D', 14, x(9:end))]
                "more or fewer values than its size says", [h matrix(6, 0, [2 2], 'D', 9, data(1:8))]
                "more or fewer values than its size says", [h packed(matrix(6, 0, [3 2], 'D', 9, data))]
                "holds more than its values", [h grown(x, y(9:end))]
                "name that MATLAB does not allow", [h nul]
                "name that MATLAB does not allow", [h odd]
                "does not hold a variable", [h packed(packed(x))]
                "does not hold a variable", [h word(15, false) word(8, false) uint8(1:8)]
                "version that does not fit", [header(512, "IM") x]
                "no byte order mark", [header(256, "XX") x]
                "too short", h(1:100)
                "points at", [headerAt(256, 128) x]
                "data of objects that is not there", [headerAt(256, 4096) x]
                };
            for k = 1:size(cases, 1)
                file = testCase.put("broken" + k + ".mat", cases{k, 2});
                testCase.verifyRefused(file, cases{k, 1});
            end
        end

        function aSecondVariableInsideOneIsNotLoadedByName(testCase)
            % A compressed element that holds two variables: load sees only
            % what the walk saw.
            data = typecast([0 1 1 2], "uint8");
            two = packed([matrix(6, 0, [2 2], 'D', 9, data), matrix(6, 0, [2 2], 'E', 9, data)]);
            file = testCase.put("two.mat", [header(256, "IM") two]);
            S = phasecont.app.FitPanel.loadData(file);
            testCase.verifyEqual(string(fieldnames(S)), "D");
        end

        function anHdf5FileBehindAnotherHeaderIsNotLoaded(testCase)
            % The first bytes say level 5 and an HDF5 file with a figure
            % named D starts at byte 512.
            D = figure(Visible = "off");
            D.CreateFcn = "setappdata(0, '" + testCase.Ran + "', 'figure')";
            inner = testCase.Folder + "/inner.mat";
            save(inner, "D", "-v7.3");
            delete(D);
            testCase.forget();
            fid = fopen(inner, "r");
            h5 = fread(fid, [1 Inf], "*uint8");
            fclose(fid);
            fill = [zeros(1, 512 - 192, "uint8") h5(513:end)];
            fill(end+1:8*ceil(numel(fill)/8)) = 0;
            carrier = matrix(9, 0, [numel(fill) 1], 'P', 2, fill);
            x = matrix(6, 0, [2 2], 'D', 9, typecast([0 1 1 2], "uint8"));
            file = testCase.put("both.mat", [header(256, "IM") carrier x]);
            testCase.assertGreaterThan(H5F.is_hdf5(file), 0);
            testCase.verifyRefused(file, "D is a figure");
            testCase.verifyNothingRan("the HDF5 part was loaded");
        end

        function anHdf5PartThatMovesIntoPlaceInTheCopyIsNotRead(testCase)
            % The HDF5 part is out of place in the file. Without the other
            % variable, which the copy leaves out, it starts at byte 512.
            % load goes by the header and reads the numbers, so the figure
            % of the HDF5 part is not built.
            D = figure(Visible = "off");
            D.CreateFcn = "setappdata(0, '" + testCase.Ran + "', 'figure')";
            inner = testCase.Folder + "/inner.mat";
            save(inner, "D", "-v7.3");
            delete(D);
            testCase.forget();
            fid = fopen(inner, "r");
            h5 = fread(fid, [1 Inf], "*uint8");
            fclose(fid);
            x = matrix(6, 0, [2 2], 'D', 9, typecast([0 1 1 2], "uint8"));
            text = matrix(4, 0, [1 4], 'S', 4, typecast(uint16('abcd'), "uint8"));
            fill = [zeros(1, 512 - 192, "uint8") h5(513:end)];
            fill(end+1:8*ceil(numel(fill)/8)) = 0;
            objects = matrix(9, 0, [1 8], '', 2, zeros(1, 8, "uint8"));
            carried = matrix(9, 0, [numel(fill) 1], 'D', 2, fill);
            % Level 4 has no header: the values of P start at byte 22.
            far = [zeros(1, 512 - 22, "uint8") h5(513:end)];
            cases = {
                "two numbers", [header(256, "IM") text ...
                    matrix(9, 0, [numel(fill) 1], 'P', 2, fill) x], ["D"; "P"]
                "data of objects", [headerAt(256, 128 + numel(text) + numel(carried)) ...
                    text carried objects], "D"
                "level 4", [level4(51, 'S', uint8('abcd'), 4) ...
                    level4(50, 'P', far, numel(far)) ...
                    level4(0, 'D', typecast([0 1 1 2], "uint8"), 2)], ["D"; "P"]
                };
            for k = 1:size(cases, 1)
                file = testCase.put("moved" + k + ".mat", cases{k, 2});
                testCase.assertEqual(double(H5F.is_hdf5(file)), 0, cases{k, 1});
                S = phasecont.app.FitPanel.loadData(file);
                testCase.verifyEqual(sort(string(fieldnames(S))), cases{k, 3}, cases{k, 1});
                testCase.verifyNothingRan(cases{k, 1});
            end
        end

        function aLinkOrAValueElsewhereIsNotRead(testCase)
            % Version 7.3: a soft link, an external link, a dataset whose
            % values are in another file, a reference and a dataset that is
            % marked as an object.
            other = testCase.Folder + "/other.mat";
            a = magic(3);
            save(other, "a", "-v7.3");
            file = testCase.Folder + "/links.mat";
            D = [0 1; 1 2]; obj = [1 2];
            save(file, "D", "obj", "-v7.3");
            fid = H5F.open(char(file), "H5F_ACC_RDWR", "H5P_DEFAULT");
            H5L.create_soft("/D", fid, "soft", "H5P_DEFAULT", "H5P_DEFAULT");
            H5L.create_external(char(other), "/a", fid, "ext", "H5P_DEFAULT", "H5P_DEFAULT");
            dset = H5D.open(fid, "/obj");
            space = H5S.create("H5S_SCALAR");
            attr = H5A.create(dset, "MATLAB_object_decode", "H5T_NATIVE_INT", space, "H5P_DEFAULT");
            H5A.write(attr, "H5ML_DEFAULT", int32(3));
            H5A.close(attr);
            H5S.close(space);
            H5D.close(dset);
            H5F.close(fid);
            S = phasecont.app.FitPanel.loadData(file);
            testCase.verifyEqual(string(fieldnames(S)), "D");

            raw = testCase.put("raw.bin", typecast([7 8], "uint8"));
            far = testCase.Folder + "/far.mat";
            save(far, "D", "-v7.3");
            fid = H5F.open(char(far), "H5F_ACC_RDWR", "H5P_DEFAULT");
            space = H5S.create_simple(1, 2, 2);
            made = H5P.create("H5P_DATASET_CREATE");
            H5P.set_external(made, char(raw), 0, 16);
            dset = H5D.create(fid, "E", "H5T_NATIVE_DOUBLE", space, "H5P_DEFAULT", made, "H5P_DEFAULT");
            name = H5T.copy("H5T_C_S1");
            H5T.set_size(name, 6);
            scalar = H5S.create("H5S_SCALAR");
            attr = H5A.create(dset, "MATLAB_class", name, scalar, "H5P_DEFAULT");
            H5A.write(attr, name, 'double');
            H5A.close(attr);
            H5S.close(scalar);
            H5T.close(name);
            H5D.close(dset);
            H5P.close(made);
            H5S.close(space);
            H5F.close(fid);
            testCase.verifyRefused(far, "keeps its values in another file");
        end

        function manyVariablesAreReadSoon(testCase)
            % load takes about half a minute for 5000 names.
            s = struct();
            for k = 1:5000
                s.("v" + k) = k;
            end
            file = testCase.Folder + "/many.mat";
            for version = ["-v7" "-v6"]
                save(file, "-struct", "s", version);
                tic
                S = phasecont.app.FitPanel.loadData(file);
                testCase.verifyLessThan(toc, 15, version);
                testCase.verifyEqual(cell2mat(struct2cell(S)).', 1:5000, version);
            end
        end

        function theTimeOfALargeFileStaysSmall(testCase)
            % A file of a million rows is read by load itself; the walk
            % reads a few bytes of it.
            file = testCase.Folder + "/large.mat";
            data = [(1:1e6).' zeros(1e6, 1)];
            save(file, "data");
            % The smallest of three times each, so that one stall does not count.
            plain = Inf;
            walk = Inf;
            for k = 1:3
                tic
                load(file, "data"); %#ok<NASGU>
                plain = min(plain, toc);
                tic
                [t, ~] = phasecont.app.FitPanel.readData(file);
                walk = min(walk, toc);
            end
            testCase.verifyLessThan(walk, 3*plain + 1);
            testCase.verifyNumElements(t, 1e6);
        end
    end
end

% ---- Level 5 bytes ----

function b = grown(element, more)
% ELEMENT with the bytes MORE at its end, counted as part of it.
b = [element more];
b(5:8) = word(numel(b) - 8, false);
end

function b = word(v, big)
v = uint32(v);
if big
    v = swapbytes(v);
end
b = reshape(typecast(v, "uint8"), 1, []);
end

function b = piece(type, data, big)
% A sub-element in the long format.
data = uint8(data);
n = numel(data);
b = [word([type n], big) data zeros(1, 8*ceil(n/8) - n, "uint8")];
end

function b = matrix(class, flags, dims, name, type, data, big)
if nargin < 7
    big = false;
end
d = int32(dims);
if big
    d = swapbytes(d);
end
body = [piece(6, word([class + 256*flags 0], big), big), ...
    piece(5, typecast(d, "uint8"), big), piece(1, uint8(name), big), piece(type, data, big)];
b = [word([14 numel(body)], big) body];
end

function b = header(version, mark, big)
b = uint8(32*ones(1, 116));
text = 'MATLAB 5.0 MAT-file';
b(1:numel(text)) = uint8(text);
v = uint16(version);
if nargin > 2 && big
    v = swapbytes(v);
end
b = [b zeros(1, 8, "uint8") typecast(v, "uint8") uint8(char(mark))];
end

function b = headerAt(version, place)
% A header that says the data of objects starts at byte PLACE.
b = header(version, "IM");
b(117:124) = typecast(uint64(place), "uint8");
end

function b = packed(in)
% The compressed element of IN, with stored blocks.
a = 1;
s = 0;
for k = 1:numel(in)
    a = mod(a + double(in(k)), 65521);
    s = mod(s + a, 65521);
end
n = numel(in);
z = [uint8([120 1 1 mod(n, 256) floor(n/256) 255-mod(n, 256) 255-floor(n/256)]) in ...
    typecast(swapbytes(uint32(s*65536 + a)), "uint8")];
b = [word([15 numel(z)], false) z];
end

function b = level4(type, name, data, rows)
% A variable of a level 4 file with ROWS rows; DATA are its bytes.
sizes = [8 4 4 2 2 1];
cols = numel(data) / (rows * sizes(floor(type/10) + 1));
b = [typecast(uint32([type rows cols 0 numel(name) + 1]), "uint8") ...
    uint8(name) 0 uint8(data)];
end
