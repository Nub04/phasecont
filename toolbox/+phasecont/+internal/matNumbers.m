function [S, other] = matNumbers(file)
% The numbers of a .mat file, without loading anything else of it.
%
%   [S, OTHER] = phasecont.internal.matNumbers(FILE)
%
% MATLAB runs code of a .mat file when it loads some kinds of variables. S has
% one field for each variable that the bytes of FILE show to be a real, full
% array of numbers. OTHER is a struct array with the fields Name, Kind
% ("complex", "sparse", "logical", "object" or "other") and Class, one element
% for each variable that was left in the file.
%
% A file of level 4 or 5 (save, -v4, -v6, -v7) is walked element by element,
% and load is given only the names that the walk proves. A file of version 7.3
% is HDF5: each dataset is checked and read with h5read, without load.
%
% A level 5 file can carry data of objects beside its variables (a table, a
% string, a figure, a function handle). MATLAB reads that data when it opens
% the file, whatever it is then asked to load. So load gets a temporary copy
% of such a file that holds its header and the proven numbers alone.
%
% A file that does not read as one of these raises phasecont:app:badOption.

info = dir(file);
if isscalar(info)
    file = fullfile(info.folder, info.name);   % one file for fopen, load and H5F
end
file = char(file);
% A file with an HDF5 signature is read as HDF5 whatever its header says.
% load does not see it then.
if H5F.is_hdf5(file) > 0
    try
        [S, other] = fromHdf5(file);
    catch err
        if startsWith(err.identifier, "phasecont:")
            rethrow(err);
        end
        refuse("MATLAB cannot read it");
    end
    return
end
[names, other, objects, spans] = walk(file);
S = struct();
if isempty(names)
    return
end
from = file;
wanted = names;
% load takes a long time for many names (half a minute for 5000). A copy
% that holds the numbers alone is loaded whole.
if objects || numel(names) > 1
    from = [tempname '.pcfit.mat'];
    removeCopy = onCleanup(@() removeFile(from));
    bytes = copyNumbers(file, spans, from);
    % A copy cut short, on a full disk, would give other numbers.
    written = dir(from);
    if written.bytes ~= bytes
        refuse("a temporary copy of it cannot be written");
    end
    wanted = {};
end
% load raises, or warns and leaves a variable out, when its values are
% damaged.
try
    S = load(from, "-mat", wanted{:});
catch
    refuse("a variable cannot be read");
end
if numel(fieldnames(S)) ~= numel(names)
    refuse("a variable cannot be read");
end
end

function bytes = copyNumbers(file, spans, copy)
% Writes COPY: the elements of FILE at SPANS, one row [start length] each,
% behind the header of FILE without its place of the data of objects. A level
% 4 file has no header. BYTES is the length COPY must have.
from = fopen(file, "r");
if from < 0
    refuse("it cannot be opened");
end
closeFrom = onCleanup(@() fclose(from));
to = fopen(copy, "w");
if to < 0
    refuse("a temporary copy of it cannot be written");
end
closeTo = onCleanup(@() fclose(to));
head = fread(from, [1 128], "*uint8");
bytes = sum(spans(:, 2));
if numel(head) == 128 && all(head(1:4) ~= 0)
    head(117:124) = 0;
    fwrite(to, head, "uint8");
    bytes = bytes + 128;
end
for k = 1:size(spans, 1)
    fseek(from, spans(k, 1), "bof");
    fwrite(to, fread(from, [1 spans(k, 2)], "*uint8"), "uint8");
end
end

function removeFile(file)
if isfile(file)
    delete(file);
end
end

function classes = numberClasses()
% The classes of numbers, in the order of the class codes 6 to 15.
classes = ["double" "single" "int8" "uint8" "int16" "uint16" "int32" "uint32" ...
    "int64" "uint64"];
end

function refuse(reason)
phasecont.internal.displayError("phasecont:app:badOption", ...
    "The .mat file cannot be checked, so nothing was loaded: " + reason ...
    + ". Save the numbers again with save, or use a .csv file.");
end

% ---- Level 4 and 5 ----

function [names, other, objects, spans] = walk(file)
% The names of the numbers of a level 4 or 5 file, the other variables,
% whether the file carries data of objects, and where each number lies.
objects = false;
fid = fopen(file, "r");
if fid < 0
    refuse("it cannot be opened");
end
closeFile = onCleanup(@() fclose(fid));
fseek(fid, 0, "eof");
total = ftell(fid);
frewind(fid);
head = fread(fid, [1 128], "*uint8");
if numel(head) >= 4 && any(head(1:4) == 0)
    [names, other, spans] = walk4(fid, total);   % as MATLAB tells a level 4 file
    return
end
if numel(head) < 128
    refuse("it is too short");
end
switch char(head(127:128))
    case 'IM'
        order = "ieee-le";
    case 'MI'
        order = "ieee-be";
    otherwise
        refuse("its header has no byte order mark");
end
if half(head(125:126), order) ~= 256
    refuse("its header names a version that does not fit its bytes");
end
% The place of the data of objects. Zeros or blanks: there is none.
subsystem = 0;
if ~all(head(117:124) == 0) && ~all(head(117:124) == 32)
    subsystem = long(head(117:124), order);
end
objects = subsystem ~= 0;

names = {};
other = struct("Name", {}, "Kind", {}, "Class", {});
seen = strings(1, 0);
spans = zeros(0, 2);
foundSubsystem = subsystem == 0;
position = 128;
while position < total
    fseek(fid, position, "bof");
    tag = fread(fid, [1 8], "*uint8");
    if numel(tag) < 8
        refuse("it ends inside a variable");
    end
    type = word(tag(1:4), order);
    bytes = word(tag(5:8), order);
    if position + 8 + bytes > total
        refuse("a variable says that it is longer than the file");
    end
    if type == 14   % miMATRIX
        if mod(bytes, 8) ~= 0
            refuse("a variable has a wrong length");
        end
        body = fread(fid, [1 min(bytes, 1024)], "*uint8");
        whole = bytes;
    elseif type == 15   % miCOMPRESSED
        packed = fread(fid, [1 min(bytes, 8192)], "*uint8");
        plain = inflateStart(packed, 1024);
        if numel(plain) < 8 || word(plain(1:4), order) ~= 14
            refuse("a compressed variable does not hold a variable");
        end
        whole = word(plain(5:8), order);
        body = plain(9:min(numel(plain), 8 + whole));
    else
        refuse("it holds something that is not a variable");
    end
    [name, kind, class] = matrixHead(body, whole, order);
    if position == subsystem
        if name ~= "" || class ~= "uint8" || kind ~= "number"
            refuse("its header points at a variable instead of the data of objects");
        end
        foundSubsystem = true;
    elseif ~isvarname(name)
        refuse("a variable has a name that MATLAB does not allow");
    elseif any(seen == name)
        refuse("the name " + name + " is in it twice");
    else
        seen(end+1) = name; %#ok<AGROW>
        if kind == "number"
            names{end+1} = char(name); %#ok<AGROW>
            spans(end+1, :) = [position, 8 + bytes]; %#ok<AGROW>
        else
            other(end+1) = struct("Name", name, "Kind", kind, "Class", class); %#ok<AGROW>
        end
    end
    position = position + 8 + bytes;
end
if ~foundSubsystem
    refuse("its header points at data of objects that is not there");
end
end

function [name, kind, class] = matrixHead(b, whole, order)
% The name, the kind and the class of the variable whose body starts with B
% and has WHOLE bytes.
[type, data, p] = part(b, 1, order);
if type ~= 6 || numel(data) ~= 8
    refuse("a variable does not start with its flags");
end
flags = word(data(1:4), order);
code = bitand(flags, 255);
isComplex = bitand(flags, 2048) ~= 0;
isLogical = bitand(flags, 512) ~= 0;
if code < 1 || code > 17
    refuse("a variable is of a kind that is not known");
end
if code ~= 17   % an object of a class has no size here
    [type, dims, p] = part(b, p, order);
    if type ~= 5 || numel(dims) < 8 || mod(numel(dims), 4) ~= 0
        refuse("a variable has no size");
    end
end
[type, data, p] = part(b, p, order);
if type ~= 1
    refuse("a variable has no name");
end
name = string(char(data));
if code == 3 || code == 17
    kind = "object";
    if code == 17
        [~, ~, p] = part(b, p, order);   % the type system
    end
    [~, data] = part(b, p, order);
    class = string(char(data));
elseif code >= 6 && code <= 15
    classes = numberClasses();
    class = classes(code - 5);
    if isLogical
        kind = "logical";
        class = "logical";
    elseif isComplex
        kind = "complex";
    else
        kind = "number";
        values(b, p, whole, dims, order);
    end
elseif code == 5
    class = "sparse";
    kind = "sparse";
    if isLogical
        kind = "logical";
    end
else
    kinds = ["cell" "struct" "" "char"];
    class = "function_handle";
    if code <= 4
        class = kinds(code);
    end
    kind = "other";
end
end

function values(b, p, whole, dims, order)
% The tag of the values of a number, which starts at P of B: the values are
% numbers, as many as the size says, and the variable ends behind them.
if p + 7 > numel(b)
    refuse("the head of a variable is cut off");
end
type = word(b(p:p+3), order);
count = bitshift(type, -16);
if count ~= 0   % the small format
    type = bitand(type, 65535);
    last = p + 7;
    if count > 4
        refuse("a variable has a wrong tag");
    end
else
    count = word(b(p+4:p+7), order);
    last = p + 7 + 8*ceil(count/8);
end
sizes = [1 1 2 2 4 4 4 0 8 0 0 8 8];   % bytes of a value, by the data type
if type < 1 || type > numel(sizes) || sizes(type) == 0
    refuse("the values of a variable are not numbers");
end
shape = arrayfun(@(k) word(dims(k:k+3), order), 1:4:numel(dims));
if any(shape > 2147483647) || count ~= prod(shape)*sizes(type)
    refuse("a variable holds more or fewer values than its size says");
end
if last ~= whole
    refuse("a variable holds more than its values");
end
end

function [type, data, next] = part(b, p, order)
% The sub-element of B that starts at P, in the long or the small format.
if p + 7 > numel(b)
    refuse("the head of a variable is cut off");
end
first = word(b(p:p+3), order);
small = bitshift(first, -16);
if small ~= 0
    if small > 4
        refuse("a variable has a wrong tag");
    end
    type = bitand(first, 65535);
    data = b(p+4:p+3+small);
    next = p + 8;
else
    type = first;
    count = word(b(p+4:p+7), order);
    if p + 7 + count > numel(b)
        refuse("the head of a variable is cut off");
    end
    data = b(p+8:p+7+count);
    next = p + 8 + 8*ceil(count/8);
end
end

function v = half(b, order)
if order == "ieee-le"
    v = double(b(1)) + 256*double(b(2));
else
    v = double(b(2)) + 256*double(b(1));
end
end

function v = word(b, order)
b = double(b);
if order == "ieee-be"
    b = b(4:-1:1);
end
v = b(1) + 256*b(2) + 65536*b(3) + 16777216*b(4);
end

function v = long(b, order)
if order == "ieee-le"
    v = word(b(1:4), order) + 4294967296*word(b(5:8), order);
else
    v = word(b(5:8), order) + 4294967296*word(b(1:4), order);
end
end

function [names, other, spans] = walk4(fid, total)
% A level 4 file: each variable is five int32 (type, rows, columns, imaginary
% part, length of the name), the name and the values.
names = {};
other = struct("Name", {}, "Kind", {}, "Class", {});
seen = strings(1, 0);
spans = zeros(0, 2);
position = 0;
sizes = [8 4 4 2 2 1];   % bytes of a value, by the precision digit
while position < total
    fseek(fid, position, "bof");
    raw = fread(fid, [1 20], "*uint8");
    if numel(raw) < 20
        refuse("it ends inside a variable");
    end
    order = "ieee-le";
    if word(raw(1:4), order) > 4052
        order = "ieee-be";
    end
    head = arrayfun(@(k) word(raw(k:k+3), order), 1:4:17);
    type = head(1);
    digits = [floor(type/1000) mod(floor(type/100), 10) mod(floor(type/10), 10) mod(type, 10)];
    if type > 4052 || digits(1) ~= (order == "ieee-be") || digits(2) ~= 0 ...
            || digits(3) > 5 || digits(4) > 2 || head(4) > 1 ...
            || head(5) < 2 || head(5) > 64 || any(head(2:3) > 2147483647)
        refuse("a variable has a wrong head");
    end
    text = fread(fid, [1 head(5)], "*uint8");
    if numel(text) < head(5) || text(end) ~= 0
        refuse("a variable has no name");
    end
    name = string(char(text(1:end-1)));
    bytes = 20 + head(5) + head(2)*head(3)*sizes(digits(3) + 1)*(1 + head(4));
    if position + bytes > total
        refuse("a variable says that it is longer than the file");
    end
    if ~isvarname(name)
        refuse("a variable has a name that MATLAB does not allow");
    elseif any(seen == name)
        refuse("the name " + name + " is in it twice");
    end
    seen(end+1) = name; %#ok<AGROW>
    if digits(4) == 0 && head(4) == 0
        names{end+1} = char(name); %#ok<AGROW>
        spans(end+1, :) = [position, bytes]; %#ok<AGROW>
    else
        kinds = ["complex" "other" "sparse"];
        kind = kinds(max(digits(4), 0) + 1);
        other(end+1) = struct("Name", name, "Kind", kind, "Class", kind); %#ok<AGROW>
    end
    position = position + bytes;
end
end

% ---- Version 7.3 ----

function [S, other] = fromHdf5(file)
S = struct();
other = struct("Name", {}, "Kind", {}, "Class", {});
fid = H5F.open(file, "H5F_ACC_RDONLY", "H5P_DEFAULT");
closeFile = onCleanup(@() H5F.close(fid));
group = H5G.get_info(fid);
for k = 0:double(group.nlinks) - 1
    name = H5L.get_name_by_idx(fid, "/", "H5_INDEX_NAME", "H5_ITER_INC", k, "H5P_DEFAULT");
    % MATLAB's own groups start with #, and no variable has such a name.
    if ~isvarname(name)
        continue
    end
    link = H5L.get_info(fid, name, "H5P_DEFAULT");
    if link.type ~= H5ML.get_constant_value("H5L_TYPE_HARD")
        other(end+1) = struct("Name", string(name), "Kind", "other", "Class", "link"); %#ok<AGROW>
        continue
    end
    [value, kind, class] = variable(fid, file, name);
    if kind == "number"
        S.(name) = value;
    else
        other(end+1) = struct("Name", string(name), "Kind", kind, "Class", class); %#ok<AGROW>
    end
end
end

function [value, kind, class] = variable(fid, file, name)
% The variable NAME of a version 7.3 file: its value when it is a number.
value = [];
kind = "other";
node = H5O.open(fid, name, "H5P_DEFAULT");
closeNode = onCleanup(@() H5O.close(node));
class = string(attribute(node, "MATLAB_class"));
if numel(class) ~= 1
    class = "";
end
if ~isempty(attribute(node, "MATLAB_object_decode"))
    kind = "object";
    return
end
isSparse = ~isempty(attribute(node, "MATLAB_sparse"));
if H5I.get_type(node) ~= H5ML.get_constant_value("H5I_DATASET")
    if isSparse && class ~= "logical"
        kind = "sparse";
    end
    return
end
if ~any(class == numberClasses())
    if class == "logical"
        kind = "logical";
    end
    return
end
type = H5D.get_type(node);
typeClass = H5T.get_class(type);
H5T.close(type);
if typeClass == H5ML.get_constant_value("H5T_COMPOUND")
    kind = "complex";
    return
end
if typeClass ~= H5ML.get_constant_value("H5T_INTEGER") ...
        && typeClass ~= H5ML.get_constant_value("H5T_FLOAT")
    return
end
% A dataset can keep its values in other files, which h5read would open.
made = H5D.get_create_plist(node);
external = H5P.get_external_count(made);
layout = H5P.get_layout(made);
H5P.close(made);
own = [H5ML.get_constant_value("H5D_COMPACT"), ...
    H5ML.get_constant_value("H5D_CONTIGUOUS"), ...
    H5ML.get_constant_value("H5D_CHUNKED")];
if external ~= 0 || ~any(layout == own)
    refuse("the variable " + name + " keeps its values in another file");
end
value = h5read(file, ['/' char(name)]);
if ~isempty(attribute(node, "MATLAB_empty"))
    % An empty array is stored as its size.
    shape = double(value(:)).';
    if numel(shape) < 2 || prod(shape) ~= 0
        refuse("the variable " + name + " says that it is empty and is not");
    end
    value = zeros(shape, class);
end
if ~isa(value, class)
    refuse("the variable " + name + " is not stored as its class says");
end
kind = "number";
end

function value = attribute(node, name)
% The value of the attribute NAME of NODE, [] when there is none. Text comes
% as one string.
value = [];
try
    a = H5A.open(node, name);
catch
    return
end
closeAttribute = onCleanup(@() H5A.close(a));
value = H5A.read(a);
if ischar(value)
    value = string(deblank(value(:).'));
end
end

% ---- zlib (RFC 1950) and deflate (RFC 1951), the first bytes only ----

function out = inflateStart(in, wanted)
% The first WANTED bytes of the zlib stream IN, fewer when the stream ends
% before, and [] when IN is no zlib stream or ends inside them.
out = zeros(1, 0, "uint8");
if numel(in) < 3 || bitand(in(1), 15) ~= 8 || bitand(in(2), 32) ~= 0 ...
        || mod(256*double(in(1)) + double(in(2)), 31) ~= 0
    return
end
in = in(3:end);
bits = double(reshape(bitand(repmat(in, 8, 1), repmat(uint8(2.^(0:7)).', 1, numel(in))) > 0, 1, []));
try
    out = deflateStart(bits, wanted);
catch err
    % A stream that ends early or points outside itself.
    if ~startsWith(err.identifier, "MATLAB:")
        rethrow(err);
    end
    out = zeros(1, 0, "uint8");
end
end

function out = deflateStart(bits, wanted)
out = zeros(1, wanted + 258, "uint8");
n = 0;
p = 1;
last = false;
while ~last && n < wanted
    last = take(1) == 1;
    switch take(2)
        case 0   % stored
            p = p + mod(1 - p, 8);
            count = take(16);
            take(16);
            for k = 1:min(count, wanted - n)
                n = n + 1;
                out(n) = take(8);
            end
        case 1   % fixed codes
            literals = code([8*ones(1, 144) 9*ones(1, 112) 7*ones(1, 24) 8*ones(1, 8)]);
            codes(literals, code(5*ones(1, 30)));
        case 2   % codes of the block
            nLit = take(5) + 257;
            nDist = take(5) + 1;
            nCode = take(4) + 4;
            order = [16 17 18 0 8 7 9 6 10 5 11 4 12 3 13 2 14 1 15] + 1;
            lengths = zeros(1, 19);
            for k = 1:nCode
                lengths(order(k)) = take(3);
            end
            lengthCode = code(lengths);
            lengths = zeros(1, nLit + nDist);
            k = 0;
            while k < nLit + nDist
                s = symbol(lengthCode);
                if s < 16
                    k = k + 1;
                    lengths(k) = s;
                    continue
                end
                value = 0;
                if s == 16
                    value = lengths(k);
                    times = 3 + take(2);
                elseif s == 17
                    times = 3 + take(3);
                else
                    times = 11 + take(7);
                end
                lengths(k + (1:times)) = value;
                k = k + times;
            end
            codes(code(lengths(1:nLit)), code(lengths(nLit+1:nLit+nDist)));
        otherwise
            break
    end
end
out = out(1:min(n, wanted));

    function codes(literals, distances)
        lengthBase = [3 4 5 6 7 8 9 10 11 13 15 17 19 23 27 31 35 43 51 59 67 83 99 115 131 163 195 227 258];
        lengthExtra = [0 0 0 0 0 0 0 0 1 1 1 1 2 2 2 2 3 3 3 3 4 4 4 4 5 5 5 5 0];
        distBase = [1 2 3 4 5 7 9 13 17 25 33 49 65 97 129 193 257 385 513 769 1025 1537 2049 3073 4097 6145 8193 12289 16385 24577];
        distExtra = [0 0 0 0 1 1 2 2 3 3 4 4 5 5 6 6 7 7 8 8 9 9 10 10 11 11 12 12 13 13];
        while n < wanted
            s = symbol(literals);
            if s < 256
                n = n + 1;
                out(n) = s;
            elseif s == 256
                return
            else
                len = lengthBase(s - 256) + take(lengthExtra(s - 256));
                d = symbol(distances) + 1;
                back = distBase(d) + take(distExtra(d));
                for j = 1:len
                    n = n + 1;
                    out(n) = out(n - back);
                end
            end
        end
    end

    function v = take(count)
        v = 0;
        for j = 0:count-1
            v = v + bits(p + j) * 2^j;
        end
        p = p + count;
    end

    function s = symbol(c)
        value = 0;
        first = 0;
        index = 0;
        for j = 1:15
            value = value + bits(p);
            p = p + 1;
            if value - first < c.Count(j)
                s = c.Symbol(index + value - first + 1);
                return
            end
            index = index + c.Count(j);
            first = 2*(first + c.Count(j));
            value = 2*value;
        end
        refuse("a compressed variable is damaged");
    end
end

function c = code(lengths)
% The canonical Huffman code of the code LENGTHS of the symbols 0, 1, ...
used = find(lengths > 0);
[~, order] = sort(lengths(used));
c.Symbol = used(order) - 1;
c.Count = accumarray(lengths(used).', 1, [15 1]).';
end
