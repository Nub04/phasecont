function text = readText(file, options)
%READTEXT Read a UTF-8 text file as a string, characters beyond U+FFFF intact.
%   TEXT = READTEXT(FILE) reads the bytes of FILE, decodes them as UTF-8 and
%   drops a leading byte order mark (U+FEFF). A character above U+FFFF, such
%   as U+1F600, comes back as its UTF-16 surrogate pair of two code units.
%   fileread(FILE, Encoding="UTF-8") turns such a character into the single
%   code unit 26, so a text that is read and written again changes bytes.
%   TEXT = READTEXT(FILE, KeepBom=true) keeps a leading byte order mark, so
%   that an editor can write the file back with the same bytes.
arguments
    file
    options.KeepBom (1,1) logical = false
end
fid = fopen(file, "r");
if fid < 0
    error("phasecont:import:file", "Cannot open the file %s.", file);
end
closer = onCleanup(@() fclose(fid));
bytes = fread(fid, Inf, "*uint8")';
clear closer
text = string(native2unicode(bytes, "UTF-8"));
if ~options.KeepBom && startsWith(text, char(65279))
    text = extractAfter(text, 1);
end
end
