function refuseExtension(file, ext)
%REFUSEEXTENSION Say why a model file cannot be read by its extension. Internal.
%   phasecont.internal.refuseExtension(FILE, EXT) raises
%   phasecont:model:badOption for a FILE whose extension EXT is none of
%   .ode, .xml, .sbml and .m: a folder, an empty name, a name with no
%   extension or another kind of file.
kinds = "The extensions are .ode, .xml, .sbml and .m.";
if file == ""
    phasecont.internal.displayError("phasecont:model:badOption", ...
        "No file name was given. %s", kinds);
elseif isfolder(file)
    phasecont.internal.displayError("phasecont:model:badOption", ...
        """%s"" is a folder, not a model file. %s", file, kinds);
elseif ext == ""
    phasecont.internal.displayError("phasecont:model:badOption", ...
        """%s"" has no extension. Write the whole file name, such as %s.ode. %s", ...
        file, file, kinds);
end
phasecont.internal.displayError("phasecont:model:badOption", ...
    "Cannot read a %s file. %s", ext, kinds);
end
