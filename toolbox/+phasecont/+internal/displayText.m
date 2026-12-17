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
%   - followed by 'a' or 'A' and then one whitespace character (a space, tab,
%     newline or any other Unicode space), which is every opening tag with
%     attributes, whatever the quoting or spacing around href and '='; or
%   - followed by '/', 'a' or 'A' and then a character that is not a letter or
%     digit (or the end), which is a closing tag </a>.
% Entities are not decoded here: '<' written as &lt; never becomes a tag, and
% the broken '<' leaves no tag for an encoded attribute to belong to.
% Not broken: '<a>' and a bare '<a' (no href can follow without whitespace),
% and math such as x<a+1, x<a*b, p<a-1, x<a)/2, x < a, a<b and x<a/2.
% A '<' at the end of the text is no longer broken, since every caller adds
% only fixed text after the message, never an 'a href' continuation.
sp = "[\s\x{0085}\x{00A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}]";
out = regexprep(string(text), "<(?=[aA]" + sp + "|/[aA](?:[^a-zA-Z0-9]|$))", "‹");
end
