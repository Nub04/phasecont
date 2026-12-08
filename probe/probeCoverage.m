function probeCoverage
% Throwaway probe: the whole suite on this release with line coverage of
% toolbox/, written to coverage.xml (Cobertura).
import matlab.unittest.plugins.CodeCoveragePlugin
import matlab.unittest.plugins.codecoverage.CoberturaFormat
root = string(getenv("GITHUB_WORKSPACE"));
cd(root);
suite = testsuite(fullfile(root, "tests"));
runner = testrunner("textoutput");
runner.addPlugin(CodeCoveragePlugin.forFolder(fullfile(root, "toolbox"), ...
    IncludingSubfolders = true, Producing = CoberturaFormat(fullfile(root, "coverage.xml"))));
r = runner.run(suite);
fprintf("PROBE TOTAL %d PASSED %d FAILED %d INCOMPLETE %d\n", numel(r), ...
    nnz([r.Passed]), nnz([r.Failed]), nnz([r.Incomplete]));
for k = find([r.Failed]), fprintf("PROBE FAILED %s\n", r(k).Name); end
end
