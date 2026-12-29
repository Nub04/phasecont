% PhaseCont
% Version 1.1.1 29-Dec-2026
% Phase planes, continuation and bifurcation analysis of ODE models.
%
% Start
%   PhaseContStudio                    - open the PhaseCont Studio window
%   fitzhugh_nagumo_example            - Hopf points of the FitzHugh-Nagumo model
%   morris_lecar_session_example       - save a diagram and replay it
%
% Open the window
%   phasecont.app.Studio               - model, phase plane, diagrams and runs
%   phasecont.app.PhasePlane           - phase plane of one model
%   phasecont.app.ModelEditor          - write a model without XPP syntax
%   phasecont.app.LatexStudio          - LaTeX with PhaseCont figures and tables
%
% Models
%   phasecont.Model                    - a model from an .ode file or from text
%   phasecont.scanModel                - report on a model file before loading it
%
% Equilibria, runs and continuation
%   phasecont.equilibrium              - one equilibrium by Newton's method
%   phasecont.equilibria               - equilibria from many starting points
%   phasecont.simulate                 - integrate a model or iterate a map
%   phasecont.phasePortrait            - a whole phase portrait in one call
%   phasecont.continuation             - follow a branch or a curve of special points
%   phasecont.continuationBatch        - several continuations at the same time
%   phasecont.closedOrbitChecks        - test closed orbit hypotheses on a region
%   phasecont.cobweb                   - cobweb plot of a map with one variable
%
% Results
%   phasecont.Point                    - an equilibrium or a special point
%   phasecont.Branch                   - a branch or a curve with its special points
%   phasecont.Trajectory               - the solution of an initial value problem
%   phasecont.Run                      - a run that does not block MATLAB
%   phasecont.Session                  - save a model and its results, and load them
%   phasecont.session.replay           - run a session again and compare
%
% Ensembles and fitting
%   phasecont.ensemble                 - many trajectories at once, CPU or GPU
%   phasecont.EnsembleResult           - the result of an ensemble
%   phasecont.gpuDevices               - the devices that can run an ensemble
%   phasecont.gpuSelfTest              - check one ensemble backend
%   phasecont.fit                      - fit parameters to data
%   phasecont.FitResult                - the result of a fit
%
% LaTeX
%   phasecont.latex.figureFromBranch   - figure data from a branch
%   phasecont.latex.pgfplots           - a figure as pgfplots LaTeX
%   phasecont.latex.specialTable       - special points as a LaTeX table
%   phasecont.latex.build              - compile a document to PDF
%
% Circuit and control calculations
%   phasecont.ee.solve                 - solve a small linear system by hand method
%   phasecont.ee.inverse               - invert a small matrix by hand method
%   phasecont.ee.jstr                  - complex numbers in the j form
%
% Settings
%   phasecont.config                   - read or set a session option
