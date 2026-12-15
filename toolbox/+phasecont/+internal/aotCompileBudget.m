function [remaining, account] = aotCompileBudget()
%AOTCOMPILEBUDGET Share 120 compiler seconds across consecutive cache misses.
% MATLAB does not signal the beginning or end of a MAT-file load to loadobj.
% Treat misses less than a minute apart as one batch in this MATLAB process.
% Rejected attempts also count as activity; cache hits do not call this gate.
persistent left lastActivity busy
if isempty(busy)
    busy = false;
end
if busy
    error("phasecont:aot:compile", "Another AOT compile is already in progress.");
end
if isempty(lastActivity) || toc(lastActivity) >= 60
    left = 120;
end
lastActivity = tic;
remaining = left;
if remaining <= 0
    error("phasecont:aot:compile", "The batch exhausted its 120 seconds of compiler time.");
end
busy = true;
started = tic;
account = onCleanup(@finish);
    function finish()
        left = max(0, left - toc(started));
        lastActivity = tic;
        busy = false;
    end
end
