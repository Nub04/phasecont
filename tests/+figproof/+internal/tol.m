function t = tol()
% TOL The named tolerances of the figure proofs.
%   Each value is an old value from tests/StrogatzFigureTest.m or one frozen
%   once by the freeze rule in
%   docs/superpowers/specs/2026-11-28-strogatz-figure-proofs-design.md, and
%   is never loosened afterwards. A claim label names the tolerance it uses
%   as [tol <name>], so a log can be searched by name.
t = struct();
t.tieF = 1e-13;     % Frozen 2026-11-29: worst 4.47e-16 (3.6.2), margin 224.
t.tieJ = 1e-7;      % Frozen 2026-11-29: worst 1.29e-08 (9.3.2), margin 7.75.
t.f = 1e-8;         % Frozen 2026-11-29: worst 2.84e-14 (9.5.1), margin 3.52e+05.
t.test = 1e-6;      % Frozen 2026-11-29: worst 5.11e-15 (10.3.4), margin 1.96e+08.
t.cusp = 1e-6;      % Frozen 2026-11-29: worst 0 (3.6.2), margin Inf.
t.eig = 1e-6;       % Old value from 6.4.7, kept.
t.iterate = 1e-15;  % Old value from 10.1.3 (RelTol), kept.
t.image = 1e-14;    % Old value from 12.2.2 (AbsTol), kept.
t.closed = 1e-6;    % Proposed 2026-12-02: probe worst 1.65e-11 (4.3.6).
t.field = 1e-12;    % Proposed 2026-12-02: probe worst 0.
end
