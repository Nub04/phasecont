function tf = isFolderLink(folder)
%ISFOLDERLINK True when FOLDER is a symbolic link or a junction. Internal.
%   On Windows every reparse point counts. A junction is one and is not a
%   symbolic link, and File.getCanonicalPath follows it only on some
%   Windows and Java versions, so its attributes are read instead.
path = java.io.File(char(folder)).toPath();
tf = java.nio.file.Files.isSymbolicLink(path);
if tf || ~ispc
    return
end
options = javaArray('java.nio.file.LinkOption', 1);
options(1) = javaMethod('valueOf', 'java.nio.file.LinkOption', 'NOFOLLOW_LINKS');
tf = java.nio.file.Files.exists(path, options) && logical( ...
    java.nio.file.Files.getAttribute(path, 'basic:isOther', options));
end
