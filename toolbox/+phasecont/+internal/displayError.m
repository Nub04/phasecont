function displayError(id, fmt, varargin)
message = phasecont.internal.displayText(sprintf(fmt, varargin{:}));
error(id, "%s", message);
end
