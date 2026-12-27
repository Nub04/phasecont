function F = rhsGaps(m, S, p, t)
%RHSGAPS The right-hand side at many points, with NaN where it is not finite.
%   F = phasecont.internal.rhsGaps(M, S, P) evaluates the model M with
%   parameter values P at the columns of S through the batch rhs, in one
%   call. The engine refuses a batch in which some value is not finite, so
%   on that refusal the columns are taken from left to right in batches
%   whose size halves after each refusal and doubles after each success. A
%   column that is refused on its own becomes NaN. Every other value that is
%   not finite becomes NaN as well, so a plot has gaps there. F has one row
%   per variable and one column per column of S. rhsGaps(M, S, P, T) takes
%   the values at the time T, for a model that uses t.
%
%   Each refused call raises an error, which costs far more than a call
%   that succeeds. A run of refused columns costs one refused call per
%   column, as a column-by-column pass would, and the batch size shrinks to
%   one in a few halvings at each edge of such a run.
arguments
    m (1,1) phasecont.Model
    S (:,:) double
    p (:,1) double
    t double {mustBeScalarOrEmpty} = []
end
at = num2cell(t);
try
    F = m.rhs(S, p, at{:});
catch err
    if err.identifier ~= "phasecont:engine:numeric"
        rethrow(err);
    end
    K = size(S, 2);
    F = NaN(numel(m.Variables), K);
    k = 1;
    b = max(1, floor(K / 2));   % the whole range was refused above
    while k <= K
        last = min(K, k + b - 1);
        try
            F(:, k:last) = m.rhs(S(:, k:last), p, at{:});
            k = last + 1;
            b = 2 * b;
        catch err
            if err.identifier ~= "phasecont:engine:numeric"
                rethrow(err);
            end
            if last == k
                k = k + 1;   % column k stays NaN
            else
                b = max(1, floor((last - k + 1) / 2));
            end
        end
    end
end
F(~isfinite(F)) = NaN;
end
