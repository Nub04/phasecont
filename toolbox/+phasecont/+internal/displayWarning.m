function displayWarning(id, fmt, varargin)
message = phasecont.internal.displayText(sprintf(fmt, varargin{:}));
warning(id, "%s", message);
end
