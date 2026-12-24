function [text, problem] = readModel(file)
%READMODEL Read a model file as text and say what is wrong with its bytes. Internal.
%   [TEXT, PROBLEM] = phasecont.internal.readModel(FILE) decodes FILE as
%   UTF-8 and keeps a byte order mark, so that the hash of the text is the
%   hash of the file. PROBLEM is "", "utf16" for a file that starts with a
%   UTF-16 byte order mark, or "notUtf8" when bytes that are not UTF-8 were
%   replaced.
[fid, why] = fopen(file, "r");
if fid < 0
    phasecont.internal.displayError("phasecont:import:file", ...
        "Cannot open the file %s. %s", file, why);
end
closer = onCleanup(@() fclose(fid));
bytes = fread(fid, Inf, "*uint8").';
clear closer
chars = native2unicode(bytes, "UTF-8");
text = string(chars);
problem = "";
if numel(bytes) >= 2 && (isequal(bytes(1:2), uint8([255 254])) ...
        || isequal(bytes(1:2), uint8([254 255])))
    problem = "utf16";
elseif ~isempty(bytes) && ~isequal(unicode2native(chars, "UTF-8"), bytes)
    problem = "notUtf8";
end
end
