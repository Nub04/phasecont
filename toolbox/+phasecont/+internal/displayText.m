function out = displayText(text)
% Break markup at the display boundary, without changing model or session data.
out = regexprep(string(text), "<(?=[aA](?:[^a-zA-Z0-9/]|$)|/?$)", "‹");
end
