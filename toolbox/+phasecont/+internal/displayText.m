function out = displayText(text)
% Break markup at the display boundary, without changing model or session data.
%
% The Command Window and error dialogs turn <a href="matlab:...">text</a>
% into a link that runs code when clicked. MathWorks documents only the form
% <a href="..."> (see 'Create Hyperlinks that Run Functions'). It does not say
% how lenient the detector is about case, quotes, extra attributes or entity
% encoding, so this rule takes the conservative side on those points.
%
% Rule: a '<' is replaced by U+2039 when it is
%   - followed by 'a' or 'A' and then one whitespace or control character
%     (space, tab, newline, any Unicode space, codes 1 to 31 and 127), which
%     is every opening tag with attributes, whatever the quoting or spacing
%     around href and '='; or
%   - followed by 'a' or 'A', then '/', then an attribute name and '=' (the
%     HTML form <a/href="...">, where '/' separates attributes); or
%   - followed by '/', 'a' or 'A' and then a character that is not a letter or
%     digit (or the end), which is a closing tag </a>.
% Not verified in MATLAB: whether the Command Window accepts the '/' or
% control-character separators, whether it decodes &lt; and whether it treats
% '< a' as a tag. The rule breaks the first two to be safe and leaves '< a'
% alone, because x < a + 1 must print unchanged.
% Not broken: '<a>', a bare '<a', and math such as x<a+1, x<a*b, p<a-1,
% x<a)/2, x < a, a<b, x<a/2 and x<a/b.
% Apply this to the complete string. A caller that appends text afterwards
% can glue 'a href' onto a trailing '<' or '<a' and reopen the gap.
ws = "\s" + string(char([133 160 5760 8192:8202 8232 8233 8239 8287 12288 1:8 14:31 127]));
sp = "[" + ws + "]";
out = regexprep(string(text), "<(?=[aA](?:" + sp + "|/\s*[a-zA-Z-]+\s*=)|/[aA](?:[^a-zA-Z0-9]|$))", string(char(8249)));
end
