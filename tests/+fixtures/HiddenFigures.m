classdef HiddenFigures < matlab.unittest.fixtures.Fixture
    % Makes the figures that a test opens without saying how invisible, and
    % closes at teardown those it left open. A visible window that stays
    % open can take the focus in a later test and become the current figure
    % there.

    methods
        function setup(fixture)
            shown = get(groot, "DefaultFigureVisible");
            before = findall(groot, "Type", "figure");
            fixture.addTeardown(@() set(groot, "DefaultFigureVisible", shown));
            fixture.addTeardown(@() delete(setdiff(findall(groot, "Type", "figure"), before)));
            set(groot, "DefaultFigureVisible", "off");
        end
    end
end
