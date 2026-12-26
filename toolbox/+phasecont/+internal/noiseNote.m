function text = noiseNote(text)
%NOISENOTE Add to a refusal of a noise model what PhaseCont does not have.
%   The engine refuses a model with noise as "for simulation only". The
%   sentence added here stands in this one place, so that phasecont.Model
%   and phasecont.scanModel say the same. A refusal for global events gets
%   it only when the engine says that the model has noise as well.
if contains(text, "for simulation only") && ...
        (~contains(text, "global events") || contains(text, "simulation only and has noise"))
    text = text + ". PhaseCont has no noise terms yet (XPPAUT runs them).";
end
end
