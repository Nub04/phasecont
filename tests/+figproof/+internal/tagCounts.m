function c = tagCounts(app, tags)
% TAGCOUNTS The number of graphics objects with each tag in APP.Axes.
%   C = figproof.internal.tagCounts(APP, TAGS) returns a row with one count
%   per entry of the string array TAGS, found with findall so that hidden
%   handles count too.
c = arrayfun(@(tag) numel(findall(app.Axes, "Tag", tag)), reshape(string(tags), 1, []));
end
