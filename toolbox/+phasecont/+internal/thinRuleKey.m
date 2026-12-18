function key = thinRuleKey(tol)
%THINRULEKEY The thin_rule entry of an IVP problem JSON. Internal.
%   KEY = phasecont.internal.thinRuleKey(TOL) is ,"thin_rule":2 when TOL is
%   not empty and "" otherwise. simulate writes it right after the thin
%   entry, so a stored problem names the split rule of the thinning that
%   made its rows: 2 is the rule of 1.0.1. A problem stored by 1.0.0 has
%   the thin entry and no thin_rule entry, and replay reads that as rule 1
%   (SPEC section 8af-2).
key = "";
if ~isempty(tol)
    key = ",""thin_rule"":2";
end
end
