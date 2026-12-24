function text = exactText(v)
%EXACTTEXT The shortest text of the finite number V that reads back as V.
text = compose("%.15g", v);
if str2double(text) ~= v
    text = compose("%.17g", v);
end
end
