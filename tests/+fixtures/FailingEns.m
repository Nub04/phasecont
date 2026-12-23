classdef FailingEns < handle
    % Stands in for phasecont.internal.Ens: every poll raises the error Err,
    % as the engine does when the worker of a run failed.

    properties
        Id (1,1) uint64 = uint64(1)
        Err
    end

    methods
        function obj = FailingEns(err)
            obj.Err = err;
        end

        function s = poll(obj) %#ok<STOUT>
            throw(obj.Err);
        end

        function cancel(~)
        end
    end
end
