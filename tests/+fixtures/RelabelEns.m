classdef RelabelEns < handle
    % A real engine run of an ensemble that reports the device WHO, a pair
    % [backend device], as the one that ran.

    properties
        Inner
        Who (1,2) string
        Id (1,1) uint64 = uint64(1)
    end

    methods
        function obj = RelabelEns(inner, who)
            obj.Inner = inner;
            obj.Who = who;
        end

        function s = poll(obj)
            s = obj.Inner.poll();
            if isfield(s, "label")
                s.label.backend = char(obj.Who(1));
                s.label.device = char(obj.Who(2));
            end
        end

        function v = copy(obj, what, count)
            v = obj.Inner.copy(what, count);
        end

        function cancel(obj)
            obj.Inner.cancel();
        end
    end
end
