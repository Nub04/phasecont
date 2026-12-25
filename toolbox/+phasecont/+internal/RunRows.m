classdef RunRows < handle
    % The rows of one engine run, copied as they arrive. Internal.
    %
    %   rows = phasecont.internal.RunRows(live)
    %   pts = rows.pull(run, st)
    %   out = rows.collect(run, st)
    %
    % Rows arrive in chunks. With live false the chunks are joined once in
    % collect, so a long run does not copy its whole matrix on every poll.
    % With live true the joined matrices are kept up to date after every
    % pull, for a caller that draws them while the run goes. runLoop and
    % runMany share this class.

    properties (Access = private)
        Live (1,1) logical = false
        Chunks = cell(1, 0)
        Have = zeros(1, 0)
        Pts = cell(1, 0)
        % Last column of each chunk, per branch (for sample).
        Ends = cell(1, 0)
    end

    properties (SetAccess = private)
        % The rows that joined and sample have put together so far.
        Assembled (1,1) double = 0
    end

    properties (Constant)
        % Rows of one piece of a pull that has a time budget.
        Piece = 25000
    end

    methods
        function obj = RunRows(live)
            obj.Live = live;
        end

        function pts = pull(obj, run, st, varargin)
            % PTS = pull(ROWS, RUN, ST, BUDGET) is copyNew; memory that runs
            % out here is phasecont:run:memory (memoryError).
            try
                pts = obj.copyNew(run, st, varargin{:});
            catch err
                told = phasecont.internal.memoryError(err);
                if told.identifier == "phasecont:run:memory"
                    throw(told);
                end
                rethrow(err);
            end
        end

        function out = collect(obj, run, st)
            % OUT = collect(ROWS, RUN, ST) is joinAll, with the same words for
            % memory that runs out.
            try
                out = obj.joinAll(run, st);
            catch err
                told = phasecont.internal.memoryError(err);
                if told.identifier == "phasecont:run:memory"
                    throw(told);
                end
                rethrow(err);
            end
        end

        function pts = copyNew(obj, run, st, budget)
            % Copies the rows that arrived since the last pull. PTS is the
            % cell of joined rows when live is on, and empty otherwise.
            % BUDGET (seconds, default Inf) bounds the time of the pull:
            % the rows are copied in pieces of Piece rows, and the pull
            % stops after the piece that passes the budget (it copies at
            % least one piece, so a run always drains). The rest waits
            % for the next pull (see drained), so a poll that a timer
            % drives takes a short time however fast the run goes.
            if nargin < 4
                budget = Inf;
            end
            piece = Inf;
            if isfinite(budget)
                piece = obj.Piece;
            end
            clock = tic;
            copied = false;
            nb = numel(st.branches);
            for b = 1:nb
                if b > numel(obj.Chunks)
                    obj.Chunks{b} = {};
                    obj.Have(b) = 0;
                    obj.Ends{b} = zeros(1, 0);
                    obj.Pts{b} = zeros(st.stride, 0);
                end
                avail = st.branches(b).points;
                while avail > obj.Have(b) && (~copied || toc(clock) < budget)
                    take = min(avail - obj.Have(b), piece);
                    copied = true;
                    block = run.copy(b, 0, obj.Have(b) + 1, take, st.stride);
                    obj.Have(b) = obj.Have(b) + take;
                    obj.Ends{b}(end+1) = obj.Have(b);
                    if obj.Live
                        obj.Pts{b} = [obj.Pts{b}, block];
                    else
                        obj.Chunks{b}{end+1} = block;
                    end
                end
            end
            if obj.Live
                pts = obj.Pts;
            else
                pts = cell(1, 0);
            end
        end

        function tf = drained(obj, st)
            % True when every row the engine reports in ST has been copied.
            tf = true;
            for b = 1:min(numel(st.branches), numel(obj.Have))
                if st.branches(b).points > obj.Have(b)
                    tf = false;
                    return
                end
            end
            tf = tf && numel(obj.Have) >= numel(st.branches);
        end

        function pts = joined(obj)
            % The rows copied so far, one matrix per branch, joined without
            % changing the chunks (for a caller that needs them all).
            pts = cell(1, numel(obj.Have));
            for b = 1:numel(obj.Have)
                if obj.Live
                    pts{b} = obj.Pts{b};
                else
                    pts{b} = [obj.Chunks{b}{:}];
                    if isempty(pts{b})
                        pts{b} = zeros(size(obj.Pts{b}, 1), 0);
                    end
                end
                obj.Assembled = obj.Assembled + size(pts{b}, 2);
            end
        end

        function pts = sample(obj, idxFcn)
            % PTS = sample(ROWS, IDXFCN) takes from each branch the columns
            % that IDXFCN(N) names (an increasing column of indices into the
            % N rows copied), without joining the chunks: the cost follows
            % the number of columns taken and of chunks, not the run length. Needs a
            % RunRows made with live off.
            pts = cell(1, numel(obj.Have));
            for b = 1:numel(obj.Have)
                idx = idxFcn(obj.Have(b));
                ends = obj.Ends{b};
                out = zeros(size(obj.Pts{b}, 1), numel(idx));
                if ~isempty(idx)
                    [~, ~, bin] = histcounts(idx - 0.5, [0 ends]);
                    for j = unique(bin(:)).'
                        sel = bin == j;
                        lo = 0;
                        if j > 1
                            lo = ends(j - 1);
                        end
                        out(:, sel) = obj.Chunks{b}{j}(:, idx(sel) - lo);
                    end
                end
                pts{b} = out;
                obj.Assembled = obj.Assembled + numel(idx);
            end
        end

        function out = joinAll(obj, run, st)
            % The result of a run that has stopped, after its last pull: a
            % struct with Status, Json, Points, Specials and Stride (see
            % runLoop). The engine handle is freed here, once the special
            % points and the last status are copied, so the engine's rows
            % are gone before the chunks are joined. Callers that delete
            % the run afterwards are safe: delete does nothing twice.
            nb = numel(st.branches);
            sp = cell(1, nb);
            for b = 1:nb
                nsp = numel(st.branches(b).specials);
                sp{b} = run.copy(b, 1, 1, nsp, st.stride);
            end
            json = run.LastStatus;
            delete(run);
            pts = obj.Pts;
            if ~obj.Live
                for b = 1:nb
                    % Fill a preallocated matrix and drop each chunk after
                    % it is copied, so the peak is the joined matrix plus
                    % one chunk instead of both in full.
                    chunks = obj.Chunks{b};
                    obj.Chunks{b} = {};
                    joined = zeros(st.stride, obj.Have(b));
                    col = 0;
                    for j = 1:numel(chunks)
                        k = size(chunks{j}, 2);
                        joined(:, col+1:col+k) = chunks{j};
                        chunks{j} = [];
                        col = col + k;
                    end
                    pts{b} = joined;
                end
            end
            out = struct("Status", st, "Json", json, ...
                "Points", {pts}, "Specials", {sp}, "Stride", st.stride);
        end
    end
end
