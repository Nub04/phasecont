function requireClaim(inst, group, word, verifier)
% REQUIRECLAIM Refuse a verifier call whose group holds no claim naming WORD.
%   figproof.internal.requireClaim(INST, GROUP, WORD, VERIFIER) raises
%   figproof:badInstance unless GROUP is nonempty and a claim of INST on
%   GROUP has WORD in its label. A verifier that checks only structure uses
%   it so that the instance must carry the oracle claim (ruling 36).
arguments
    inst (1,1) struct
    group (1,1) string
    word (1,1) string
    verifier (1,1) string
end
cs = inst.claims;
if group == "" || ~any([cs.Group] == group & contains([cs.Label], word))
    error("figproof:badInstance", "Figure %s: %s needs a %s claim on a group.", ...
        inst.figure, verifier, word);
end
end
