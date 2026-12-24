classdef ThinKeeper < handle
    % Holds the MarkedClean listener of a thinned line (see drawThin). The
    % line keeps this object in its application data. The listener is not
    % saved with a figure, which could not load one.

    properties (Transient)
        Listener = []
    end
end
