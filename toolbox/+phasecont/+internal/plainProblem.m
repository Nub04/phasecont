function tf = plainProblem(text)
%PLAINPROBLEM True when a stored problem text has only plain characters. Internal.
%   TF = phasecont.internal.plainProblem(TEXT) is true when TEXT has no
%   character other than ASCII letters and digits, space, tab, line feed,
%   carriage return and _ . , : " [ ] { } + -. The problem texts that
%   simulate, continuation and equilibrium write use only these. A session
%   file or a MAT file can hold any text as the problem of a stored run, and
%   the engine names the first key it does not know in its refusal, which
%   MATLAB shows as the error message, so a stored problem is sent to the
%   engine again only when this is true. Without < and > in it, the message
%   cannot carry a link that MATLAB would run on a click.
arguments
    text (1,1) string
end
allowed = [char(65:90) char(97:122) '0123456789 _.,:"[]{}+-' char([9 10 13])];
tf = ~ismissing(text) && all(ismember(char(text), allowed));
end
