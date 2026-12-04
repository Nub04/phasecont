classdef RecordingCase < handle
    % RECORDINGCASE A test-case stand-in that records failed verifications.
    %   Every figproof helper reports only through verifyTrue, so this class
    %   has no other method. Failures holds one diagnostic per failed call,
    %   in call order. A call passes only on a logical scalar true, as
    %   TestCase.verifyTrue does.
    properties
        Failures (1,:) string = strings(1, 0)
    end
    methods
        function verifyTrue(obj, ok, diag)
            arguments
                obj
                ok
                diag = ""
            end
            if ~(islogical(ok) && isscalar(ok) && ok)
                obj.Failures(end + 1) = join(string(diag), " ");
            end
        end
    end
end
