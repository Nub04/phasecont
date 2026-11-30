function inTieBox(tc, inst, X, P, options)
% INTIEBOX Check that the points a verifier evaluates lie in the tie box.
%   figproof.internal.inTieBox(TC, INST, X, P, Label = L) checks that every
%   state lies in INST.box and every parameter vector in INST.pbox.
%   figproof.tieRhs ties INST.f and INST.J to the engine model only on those
%   boxes, so a verifier that evaluates them anywhere else checks the engine
%   against a function nothing has tied. X holds states as columns, either
%   one n-by-m matrix or a cell of them; P holds parameter vectors the same
%   way, np-by-m or a cell. The pairing of states with parameters does not
%   matter, since the two boxes are separate. D is the largest distance of
%   any entry outside its [lo hi] range: 0 when every entry is inside, NaN
%   when an entry is NaN or complex or a block has the wrong number of
%   rows. It must equal 0. It prints one figproof-check line through
%   figproof.internal.check. The central-difference stencils of locus and
%   map (offsets 1e-6) are not points of the curve and are not checked.
arguments
    tc
    inst (1,1) struct
    X
    P
    options.Label (1,1) string = ""
end
d = max([gap(X, inst.box), gap(P, inst.pbox)], [], "includenan");
figproof.internal.check(tc, d, 0, Label = options.Label);
end

function d = gap(V, box)
% The largest distance of an entry of V outside its row of BOX.
if ~iscell(V)
    V = {V};
end
d = 0;
for k = 1:numel(V)
    v = V{k};
    if ~(isfloat(v) && isreal(v) && ismatrix(v) && size(v, 1) == size(box, 1))
        d = NaN;
        return
    end
    g = max(box(:, 1) - v, v - box(:, 2));
    d = max([d; g(:)], [], "includenan");
end
end
