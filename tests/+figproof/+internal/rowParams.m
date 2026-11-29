function p = rowParams(inst, free, alpha)
% ROWPARAMS The parameter vector of one row: pbase with the free entries set.
%   P = figproof.internal.rowParams(INST, FREE, ALPHA) returns INST.pbase
%   with P(FREE) = ALPHA. FREE holds distinct indices into pbase and ALPHA
%   one value per index. Both empty give pbase, a 0-by-1 column for a model
%   without parameters.
arguments
    inst (1,1) struct
    free double
    alpha double
end
if numel(free) ~= numel(alpha)
    error("figproof:badInstance", "Figure %s: %d free parameters but %d values.", ...
        inst.figure, numel(free), numel(alpha));
end
np = numel(inst.pbase);
if ~all(free == round(free) & free >= 1 & free <= np)
    error("figproof:badInstance", "Figure %s: a free index is not in 1 to %d.", ...
        inst.figure, np);
end
if numel(unique(free)) ~= numel(free)
    error("figproof:badInstance", "Figure %s: a free index appears twice.", ...
        inst.figure);
end
p = inst.pbase;
p(free) = alpha(:);
end
