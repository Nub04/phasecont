function tf = otherModelObject(a, m)
%OTHERMODELOBJECT True when A does not go with the model M.
%   TF = phasecont.internal.otherModelObject(A, M) takes A, the model of a
%   start point or branch, which may be empty. TF is true for a deleted
%   model, another model text or other parameter names. A model built or
%   loaded again from the same text goes with M.
tf = ~isempty(a) && a ~= m && ~(isvalid(a) && a.SourceSha256 == m.SourceSha256 ...
    && isequal(a.Parameters, m.Parameters));
end
