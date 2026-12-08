function probeLatex
% Throwaway probe: the LaTeX, app and runBounded tests with TeX installed and
% the Strogatz app rows on.
cd(getenv("GITHUB_WORKSPACE"));
r = [runtests("tests/LatexTest.m"), runtests("tests/LatexStudioTest.m"), ...
    runtests("tests/RunBoundedTest.m"), ...
    runtests("tests/StrogatzFigureTest.m", "ProcedureName", "plotTrueDraws"), ...
    runtests("tests/AppTest.m"), runtests("tests/ModelEditorTest.m")];
fprintf("PROBE TOTAL %d PASSED %d FAILED %d INCOMPLETE %d\n", numel(r), ...
    nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]));
for k = find([r.Failed] | [r.Incomplete])
    fprintf("PROBE NOTPASSED %s\n", r(k).Name);
end
assert(~any([r.Failed]), "Some tests failed.");
end
