classdef ContextCase < handle
    % CONTEXTCASE Forward verifications to another test case with a prefix.
    %   C = figproof.internal.ContextCase(INNER, CONTEXT) passes each
    %   verifyTrue on to INNER with CONTEXT and ": " in front of the
    %   diagnostic, so a sampled failure names its theorem, row and draw.
    properties (SetAccess = immutable)
        Inner
        Context (1,1) string
    end
    methods
        function obj = ContextCase(inner, context)
            obj.Inner = inner;
            obj.Context = context;
        end

        function verifyTrue(obj, ok, diag)
            arguments
                obj
                ok
                diag = ""
            end
            obj.Inner.verifyTrue(ok, obj.Context + ": " + join(string(diag), " "));
        end
    end
end
