# PhaseCont

PhaseCont (working name) is a MATLAB toolbox for phase-plane and bifurcation analysis of ODE models. It reads XPP/XPPAUT `.ode` files and runs its own continuation engine, written in Rust. MATLAB is the front end for the API, the phase-plane app, plots and sessions. Rust does the parsing, code generation, JIT compilation and all of the numerics, in `f64`.

## What it does

- Parse `.ode` files, with diagnostics that give file, line and column (`phasecont.Model`).
- Integrate trajectories with the Dormand-Prince 5(4) pair (`phasecont.simulate`).
- Find equilibria with Newton's method from one start (`phasecont.equilibrium`) or from a grid of starts on several CPU threads, with the duplicates merged (`phasecont.equilibria`).
- Continue equilibria in one parameter and detect fold (LP), branch point (BP) and Hopf (H) points, with their normal form coefficients (`phasecont.continuation`).
- Continue limit cycles from a Hopf point by orthogonal collocation and detect folds (LPC), period doublings (PD) and Neimark-Sacker (NS) points from the Floquet multipliers.
- Continue LP, H, LPC, PD and NS points in two parameters, and detect their codim-2 points: CP, BT, ZH, GH and HH on LP and H curves, LPPD, LPNS, CPC and R1 on LPC curves, LPPD, PDNS, GPD and R2 on PD curves, and R1 to R4, LPNS, PDNS and CH on NS curves.
- Continue curves of orbits homoclinic to a saddle in two parameters, from a long-period orbit of a cycle branch or from a given orbit, and detect the codim-2 points NSA, BLS, BLU, NSF, NDS, NDU, TLS, TLU, ZES, ZEU, OFS and OFU (`Type = "HOM"`). The inclination flips IFS and IFU need `InclinationFlips = true`, because they cost an adjoint solve at every point.
- Move the collocation mesh of cycles and homoclinic orbits every k steps (`MeshAdapt = k`). The default is 3 for ODE models and 0 for delay cycles.
- Continue the equilibria of a delay model, one that calls `delay(x, tau)`, with the characteristic roots counted at every point (`Roots`), and detect LP, BP and H points. Follow the Hopf curves of a delay model in two parameters with their BT and ZH points, GH points with `Lyapunov = true` and HH points with `Roots`. `Coefficients = true` adds the zero-Hopf and Hopf-Hopf normal form coefficients.
- Continue the cycles that branch off a Hopf point of a delay model, with their Floquet multipliers (`Floquet`) and their LPC, PD and NS points. `Detect = "BPC"` labels the branch points of the discretized cycle problem, and `Switch = "BPC1"` follows the branch that leaves one.
- Integrate many trajectories of one model at once, for a grid of start states or parameter sets, on the CPU or on a GPU through CUDA, OpenCL or Metal (`phasecont.ensemble`). `Precision` has no default. Single-precision results are labeled as such, and `refine` runs a member again in double precision on the CPU. `phasecont.gpuDevices` lists the devices, and `phasecont.gpuSelfTest` checks one against exact solutions.
- Fit model parameters to trajectory data with the Levenberg-Marquardt method, one ensemble call per iteration, in double precision on the CPU (`phasecont.fit`). `Starts` runs several start points in one ensemble call per iteration. It fits ODE models only.
- Run several continuations at the same time, one engine thread each (`phasecont.continuationBatch`), for both directions of a branch, several start points or a family of parameter values.
- Write a branch as a pgfplots figure and its special points as a booktabs table, compile the document with `latexmk`, or edit it in the LaTeX studio app (`phasecont.latex`, `phasecont.app.LatexStudio`).
- Save a model and its results to a session file, load it again, and replay every run to check the result (`phasecont.Session`, `phasecont.session.replay`).
- Open PhaseCont Studio from the Apps tab (the app named PhaseContStudio) or with `phasecont.app.Studio`: one window with the model editor, the 2D and 3D phase plane, the bifurcation diagram, runs of every continuation type, ensembles, fits, sessions, Copy as script and LaTeX export, in a light or dark theme. See "PhaseCont Studio" below. `phasecont.Run` runs a continuation or an ensemble without blocking MATLAB.
- Explore a model in the phase-plane app, with direction field, nullclines, trajectories and equilibria (`phasecont.app.PhasePlane`). The app finds the equilibria in the window by itself and labels each with its type; on a map it finds the fixed points. For a model with three or more variables the z axis list switches the app to a 3D view with rotation, 3D runs, a 3D direction field and equilibria found in the box. The list "Coordinates" reads a model written in polar, cylindrical or spherical coordinates (spherical with `Convention="math"` or `Convention="iso"`, the ISO 80000-2 convention) and draws it in Cartesian space with the direction field pushed forward through the coordinate map; the list "Grid" adds a polar, cylindrical or spherical guide grid to any model and gives the click readout in those coordinates.
- Draw a phase portrait in a normal figure with one call (`phasecont.phasePortrait`), and turn a branch or a trajectory into a table for `writetable` (`toTable`).
- Test the hypotheses of the closed-orbit criteria of a planar ODE (gradient system, Lyapunov function, Dulac function, trapping region) at the samples of a rectangle, with exact derivatives (`phasecont.closedOrbitChecks`). A check that holds says so at the samples only.
- Solve or invert a small real or complex linear system by Cramer's rule, the adjugate or Gauss-Jordan, with the determinants or row steps shown, and print complex numbers in the `3 - j4` form with engineering E notation such as `9.78E3` (`phasecont.ee.solve`, `phasecont.ee.inverse`, `phasecont.ee.jstr`).
- Iterate maps (`x(t+1)=...`), find their fixed points and period-k points with their multipliers, continue them in one parameter with LP, BP, PD and NS points and their normal form coefficients, and follow their LP, PD and NS curves in two parameters with codim-2 labels. The phase-plane app and `phasecont.cobweb` draw maps, and `phasecont.ensemble` iterates them. [Maps](#maps) has examples.
- Build a model from equation text, a table, a MATLAB function handle, a MATLAB function file or an SBML file, with no `.ode` file (`phasecont.Model.fromEquations`, `fromTable`, `fromFunction`, `fromFile`), or type it into the model editor (`phasecont.app.ModelEditor`).
- Check a model file before you load it, for control characters, `#include` lines, `@` options that name a library, unsupported statements and the engine's limits (`phasecont.scanModel`). The check never builds or runs the model.

`Lyapunov`, `Coefficients` and `Floquet` (delay models), `InclinationFlips` (homoclinic curves) and `Detect = "BPC"` (delay cycles) are off unless you pass them, because each one adds work at every point. `help phasecont.continuation` describes them.

Users never need a compiler. The engine ships as a prebuilt library, and models are compiled to native code inside the MATLAB process. When `mex` finds a C compiler, `phasecont.config("Codegen", "aot")` builds new models as C libraries instead. If that build or its load fails, the model runs on the JIT and a `phasecont:aot:*` warning says so.

Uncached AOT builds in one MATLAB process share 120 seconds of compiler time. After 60 seconds without a compile or a rejected compile attempt, the next build receives a fresh budget. Cache hits do not consume compiler time. When the budget is exhausted, PhaseCont uses the JIT. A compile that needs more than the remaining budget is stopped, so a single compile of more than 120 seconds also ends on the JIT, with the warning `phasecont:aot:compile`. The emitted C is limited to 16 MiB, and the cache folder to 512 MiB, counted when a new library is added. When a new library would pass the cap, the least recently used libraries are deleted to make room, and staging folders older than 24 hours are removed. On Windows, a library that this MATLAB process built or loaded is never deleted, so AOT builds fall back to the JIT with "Cache exceeds 512 MiB and no library can be evicted" only when every remaining library is one of those (on Linux and macOS only the library being added is protected). A build that fails to produce a library says "Compiled library missing". The resident memory of the compiler process tree is limited to 2048 MiB, checked by sampling (about once a second, every 5 seconds on Windows): a build that passes it is stopped and the model uses the JIT, but a compiler that allocates faster than the sampling can pass the limit before it is stopped.

The `.ode` reader refuses some XPPAUT constructs, and delay models run only in `continuation`. [What the `.ode` reader refuses](#what-the-ode-reader-refuses) lists them.

## Requirements

### Minimum

- MATLAB R2025b or later. The automated tests run on R2025b and R2026b.
- Base MATLAB only. No add-on toolbox and no compiler is needed.
- About 71 MB of disk space for the toolbox (version 1.1.1 is a download of about 25 MB). This does not include MATLAB.
- Memory, processor and operating system: what MathWorks asks for your MATLAB release ([Windows](https://www.mathworks.com/support/requirements/matlab-system-requirements.html), [Linux](https://www.mathworks.com/support/requirements/matlab-linux.html), [Mac](https://www.mathworks.com/support/requirements/matlab-mac.html), [older releases such as R2025b](https://www.mathworks.com/support/requirements/previous-releases.html)), plus this:

| Platform | PhaseCont needs | MATLAB releases tested |
|---|---|---|
| Windows (win64) | nothing more | R2025b, R2026b |
| Linux (glnxa64) | glibc 2.28 or later | R2025b, R2026b |
| macOS on Apple silicon (maca64) | macOS 14 or later | R2025b, R2026b |
| Intel Mac (maci64) | macOS 14 or later | R2025b |

- R2025b is the last MATLAB release for Intel Macs, so an Intel Mac stays on R2025b; newer MATLAB releases do not run there.
- R2026b itself needs macOS 15 or later, so on macOS 14 use R2025b. PhaseCont has not been tested on macOS 14.
- MATLAB Online is not supported.

### Optional

A GPU is used only by `phasecont.ensemble`, which also runs on the CPU. [Test your GPU](#test-your-gpu) says which devices have run and how to check yours.

| GPU route | What it needs |
|---|---|
| CUDA, for NVIDIA on Windows and Linux | NVRTC, and an NVIDIA driver that reports CUDA 13.0 or later, or a CUDA version no older than the NVRTC in use. NVRTC 13, which MATLAB R2026b on Windows includes, compiles only for compute capability 7.5 or later (Turing, for example GTX 16 and RTX 20, and newer). Older NVIDIA cards have not been tested; try `Backend="opencl"` there |
| OpenCL, for NVIDIA, AMD and Intel | the vendor's driver with OpenCL 1.2 or later, and on Linux the OpenCL loader (`libOpenCL.so.1`). Double precision needs `cl_khr_fp64` |
| Metal, for Apple GPUs | only what macOS includes; single precision only |

Compiling LaTeX output needs `latexmk` on the `PATH`, from TeX Live or MiKTeX (MiKTeX has not been tested), with the `pgfplots` and `booktabs` packages and, for `Standalone = true`, the `standalone` class. Writing the `.tex` files needs no TeX. See [LaTeX figures and tables](#latex-figures-and-tables).

The AOT speed-up is off until you call `phasecont.config("Codegen", "aot")`. It needs a C compiler that `mex` can use (`mex -setup C`). Without one, models run on the built-in JIT compiler. See [What it does](#what-it-does) for its limits.

## Install

1. Download `PhaseCont-<version>.mltbx` from the [Releases page](https://github.com/Nub04/phasecont/releases). It holds the binaries of all four platforms (win64, glnxa64, maca64 and maci64), installs on every one of them and has MATLAB R2025b as its minimum release; MATLAB loads the binaries of its own platform. Intel Macs and Apple silicon Macs install the same file. `SHA256SUMS` next to the package lists its checksum.
2. Open the `.mltbx` file in MATLAB, or run `matlab.addons.install("PhaseCont-<version>.mltbx")` with the version in the file name.
3. Check the install:

   ```matlab
   which phasecont.Model
   ```

The macOS binaries carry an ad hoc signature and are not signed or notarized by Apple. If macOS refuses to load `pckern.mexmaca64` (`pckern.mexmaci64` on an Intel Mac) or `libpckern.dylib`, for example with a dialog saying it cannot verify the file, remove the quarantine attribute from the `+phasecont` folder of the toolbox, which holds the binaries, and start a new MATLAB:

```matlab
d = fileparts(which("phasecont.Model"));
system(sprintf('xattr -dr com.apple.quarantine "%s"', d));
```

Please also open an issue with the message, since nobody has installed PhaseCont on a physical Mac yet.

The Windows files `pckern.mexw64` and `pckern.dll` are not signed either. When Smart App Control of Windows 11 is on and cannot judge a program, it blocks one that has no valid signature, and MATLAB then reports `MATLAB:mex:ErrInvalidMEXFile`. It blocked locally built copies of these files on the development machine. The released package has not been tried on a machine with Smart App Control on. To see whether it is on, run this in PowerShell:

```powershell
(Get-MpComputerStatus).SmartAppControlState
```

Smart App Control has no exception for a single program. It can be turned off in Windows Security under App & browser control ([Microsoft's answers](https://support.microsoft.com/en-us/windows/security/threat-malware-protection/smart-app-control-frequently-asked-questions)), which takes its protection away from every program on the computer, so weigh that first. If you do not want that, run PhaseCont on a machine where it is off. Before you decide, check that the download matches `SHA256SUMS` (`Get-FileHash PhaseCont-<version>.mltbx` in PowerShell), and please open an issue with the message.

## From an equation to a bifurcation diagram

You do not need to know XPP. A model is one equation per variable that says how the variable changes in time (`x'` means dx/dt). A bifurcation diagram shows where the model can rest (its equilibria) as one parameter changes, and where their number or their stability changes. This example uses x' = r*x - x^3. For r < 0 it can rest only at x = 0. For r > 0 it can rest at x = 0 and at x = sqrt(r) or x = -sqrt(r).

1. Start Studio:

   ```matlab
   app = phasecont.app.Studio;
   ```

2. In the Model panel on the left, on the Equations tab, type into the three boxes:

   | Box | Type |
   |---|---|
   | Equations | `x' = r*x - x^3` |
   | Parameters | `r = -1` |
   | Initial | `x = 0.5` |

3. Press Check. The panel says "OK: 1 variable(s) (x), 1 parameter(s)." and the model opens in the Plane panel. It has one variable, so the Time tab comes up with x against t: the curve starts at 0.5 and falls to 0, and short lines show the slope everywhere else. The Points list at the right shows one equilibrium, P1, at x = 0, with the type "stable". Above the plot is a slider for r that runs from -2 to 1.
4. Press Diagram at the end of the slider row. Studio follows P1 over the range of the slider, both ways, and then the branch that crosses it. In a window narrower than about 1450 pixels it switches to the tab "Diagram and runs"; in a wider one the diagram is beside the plane.
5. Read the diagram. The line x = 0 is solid for r < 0, where this equilibrium is stable, and dashed for r > 0, where it is not. The two curves x = sqrt(r) and x = -sqrt(r) start at r = 0 and are solid. The dotted pink line is the r of the plane. At r = 0 is a mark labeled "BP, LP": BP is a branch point, where two branches cross, and LP is a fold, where the curved branch turns back.
6. Click the mark. The status line at the bottom says "r = 0. BP is a branch point." and what Start would do from there.
7. Click the upper curve near r = 0.5. The plane takes the r of that point and computes its run again. If the diagram has its own tab, go back to the Workspace tab: the curve now rises to the equilibrium near x = 0.7, and the Points list shows that one as stable and x = 0 as unstable. The third equilibrium, near x = -0.7, is outside the window of this plot.

[PhaseCont Studio](#phasecont-studio) describes the rest of the window. If you know XPPAUT, [docs/xppaut.md](docs/xppaut.md) says where its menus are. [First run](#first-run) has examples in code.

## Upgrading

Close every MATLAB session that has used PhaseCont before you install a new version or uninstall the old one. The MEX gateway never unloads the engine library while MATLAB runs, so the old files stay locked and the upgrade fails with "Permission denied". Start a new MATLAB. If you installed 1.0.0-preview, uninstall it in the Add-On Manager there before you install a release. Then install the new `.mltbx`.

Coming from 1.1.0:

- Some results change. The part "Results that can differ from 1.1.0" of [CHANGELOG.md](CHANGELOG.md) names each change and why the new result is right. For example, a model that uses `t` and has no `Hmax` now takes steps no longer than the time span divided by 2000 in `simulate`, DP5 ensembles, `fit` and the Studio plane, and the multipliers of delay cycles and the normal form coefficients at LPC, PD and NS points of cycles are computed another way.
- Sessions saved by 1.1.0 and earlier open. Replay runs each stored run with the settings it was saved with, so the new step cap does not apply to them. A run that one of the changes touches can give other numbers, and replay reports the difference.

## PhaseCont Studio

Studio is one window for a whole analysis: the model, the phase plane, the bifurcation diagram, runs, ensembles, fits, sessions and LaTeX export. Its panels call the API below. Copy as script writes the plane runs and the branches as MATLAB code (step 12 says what it leaves out).

1. Install the toolbox (see Install above) and start a new MATLAB.
2. Open Studio from the Apps tab (the app named PhaseContStudio) or from the command line:

   ```matlab
   app = phasecont.app.Studio;                       % or Studio(Theme = "dark")
   ```

   The Apps gallery shows the generic app icon, because MATLAB gives no way to set one for an app in a toolbox package. `Theme` is "auto", "light" or "dark", and the Theme list in the toolbar changes it later. In a window narrower than about 1450 pixels the Diagram, Run, Ensemble and Fit panels move into a tab named "Diagram and runs" next to Workspace.
3. Open a model. Type or load it in the Model panel (tabs Equations, Table and Source, and Check), or start from a model you already have:

   ```matlab
   m = phasecont.Model(fullfile(fileparts(which("morris_lecar_session_example")), "morris_lecar.ode"));
   app = phasecont.app.Studio(Model = m);
   ```

   Until a plane is open, the Run, Ensemble and Fit tabs hold a note. The commands `phasecont.app.ModelEditor`, `PhasePlane` and `LatexStudio` open the same window on their own panel.

   The list "Examples and recent" in the toolbar opens built-in examples (van der Pol, pitchfork, pendulum, Lorenz, the logistic map and others) and the files you opened last. An empty window shows the first steps with the buttons Open example and Open file.

   In the Model panel the initial values are optional. A model that you type or open there starts with its opening picture: the arrows, the nullclines, the equilibria in the window and one run from the initial values. Without them there is no run yet, and the status line asks for the missing ones by name. A `.ode` file with no `init` line starts at 0. An ODE with no `@ total` runs with T = 20 and a map with N = 100, which the box marks "(default)". `Studio(Model = m)` opens with no arrows, no nullclines and no run. A session opens with the runs that it holds, and with the arrows and the nullclines on when it was saved that way. Press Nullclines, Arrows or Run to add them.
4. Work in the plane. A click in the plot starts a run from that point. In the 2D plot the wheel zooms about the pointer, and a drag with the right or middle button, or with Shift or Ctrl held, moves the window. The buttons above the plot act on it:
   - Nullclines and Arrows draw the nullclines and the direction field.
   - Backward makes runs go both ways in time. The arrow head on each run shows the direction of time.
   - Fill starts 16 runs from a 4 by 4 grid inside the window.
   - Clear removes the runs and points.
   - Reset puts back the parameters, start values, T, window, direction and slider ranges that the model opened with and draws the opening picture again. Branches in the diagram stay.
   - Fit sets the window to the runs and equilibria on screen.
   - More opens the settings: the axes, the direction, what a click does, the window, the z axis, the coordinates, the grid and "Find equilibria". It also has Hold (keeps a faded copy of the curves while you change a parameter), Manifolds (draws the stable and unstable manifolds of the saddle you picked), Section (marks where the runs cross a value of a variable, or once every period), Angle x, y (draws a variable whose equations repeat every 2 pi as an angle) and Save picture.

   The row under the plot holds the start values of the plotted variables, Run, Continue, which goes on with the last runs over another T, and T with buttons that halve and double it. The other variables are in the Slice table. Changing T computes the runs on screen again.
5. Move values with the sliders. The rows under the buttons move a parameter, an initial value or T while the plot follows, and "+" adds up to three. The Diagram button on a parameter row follows the equilibria in the window in that parameter over the range of the slider, both ways, together with the branches from the branch points it finds (at most 20 of each), and shows the diagram. With the Steps box of the Run tab empty it takes at most 5000 steps each way, and a second press for the same parameter replaces the branches of the last press unless a run was started from them or they are in a saved session. "+ Case" stores the present parameter values as a button that sets them again. A right click on the button renames, replaces or deletes the case. Each `set` block of a `.ode` file has a button there too.
6. Read the points. The window finds the equilibria in the plane by itself, names them P1, P2 and so on, marks each with its type and lists them in Points. A click on a mark picks the point. Change a parameter in the Parameters panel and the runs and the search are computed again. For a model with two variables that does not use t, the T-D tab gives the trace T, the determinant D and T^2 - 4D of each point and marks it on the trace-determinant plot. The "Closed orbits" tab tests a gradient system, a Lyapunov function, a Dulac function or a trapping region at samples of a rectangle, as `phasecont.closedOrbitChecks` does. Samples are not a proof. The line under the plot says what the colors and marks mean. In a narrow window the columns beside the plane become the tabs Points and Model.

   The Time tab draws the variables of the runs, and the aux quantities of the file if you choose them in the list, against t. It gives the period of the last run when the run closes on itself. With two or more runs, each run has the color it has in the plane and the variables differ by line style. An ODE with one variable opens there, with its slope field, and its 2D tab draws the phase line. A delay model with one variable has no phase plane: its plot stays empty, and you start runs in the Run tab with State, Roots N and ReMin. For three or more variables, pick a z axis under More to use the 3D tab: a drag turns the view and the wheel zooms. Pop out copies the view into a plain figure.
7. Run a continuation and read the diagram. Pick a row of the Points list, choose the curve type, the free parameter, From, To and Steps in the Run tab and press Start. MATLAB stays free: the branch is drawn while it runs, stable parts solid, unstable parts dashed, with its special points labeled. Cancel keeps the points so far. A labeled point offers its valid curve types (for example an H point offers LC, and a BP point offers its switch). Click a point of the diagram to move the plane to that parameter value and state; the runs of the plane are computed again. The wheel zooms the diagram, the right or middle button moves it and a double click shows all of it. The y axis list has the period and the frequency of cycles, Marks puts a diamond on each branch where it passes a parameter value you type, Delete branch removes the branch you clicked last and Export numbers writes the branches to a CSV file or the workspace. From run starts a branch of cycles from the last run of the plane. Two-parameter curves (LP, H, LPC, PD, NS, HOM) are drawn in a parameter plane that you choose in the view box next to Clear. The line under the diagram says what its lines and marks mean; the cycles of a delay model are dotted, since their stability is not computed.
8. Run an ensemble. The Ensemble tab starts a grid of start states over the plane window (10 per axis at first), without blocking MATLAB, and draws the end states or the trajectories in the plane, with a table by status. Show "Basins" colors each start by the stable equilibrium that its run ends at. For a map, Orbit diagram plots the values that the map settles on against one parameter.
9. Fit parameters. The Fit tab takes data from a file or a workspace variable, the parameters to fit and their starts, and draws the fitted trajectory in the plane and, with the data, in the Time tab. It calls `phasecont.fit`.
10. Change the coordinates. The Coordinates list under More reads a model written in polar, cylindrical or spherical coordinates, and the Grid list draws guide rings and spokes on any model. The Ensemble panel works in these planes: its start grid covers the display window, and points that cannot be mapped back to model coordinates are dropped and counted in the status line.
11. Save a session. Save session writes the plane runs, the view of the plane, the cases, the branches of the diagram and the filled boxes of the Run tab to a `.json` file, Open loads one, and Replay runs a session file again and compares the result. From a script:

    ```matlab
    app.saveSession("ml.pcsession.json");
    app.openSession("ml.pcsession.json");
    res = app.replaySession("ml.pcsession.json");
    ```

   A session with no run and no branch replays nothing. `app.replaySession` says so in the status line, and `phasecont.session.replay` gives the warning `phasecont:session:noRuns`.

12. Copy as script. The toolbar button puts MATLAB code that repeats the plane runs and every branch on the clipboard. A branch that came from a session file is not run again: the code reads it from that file, which has to stay unchanged. The code draws the nullclines and arrows of an ODE with two variables in Euclidean coordinates and leaves out the cases, the section marks, the ensemble and the fit. From a script, `txt = app.scriptText()` returns the code and `app.copyScript()` also copies it. Export LaTeX writes an article with a figure and tables of the branches and the model source (`app.exportLatex("ml.tex", Branch = 1, Digits = 6, Model = true)`; Branch and Digits go together, and `Model = true` alone writes only the model).

One run goes at a time (a continuation, an ensemble, a fit or a replay). While it goes, saving, opening, scripting, exporting and a change of a parameter in the plane are refused with `phasecont:app:busy`. Cancel and display changes stay allowed. The close button frees the window, and `delete(app)` does the same from a script. When the diagram holds branches that are not in a saved session, the close button, Open and the Clear button of the diagram ask before they discard them, and the Model panel asks before it takes a changed model. When the LaTeX tab holds text that is not saved, its New and Open buttons, Export LaTeX and the close button ask too. `delete(app)` never asks.

## First run

The toolbox ships two examples. The FitzHugh-Nagumo example finds two Hopf points:

```matlab
branches = fitzhugh_nagumo_example();
```

The Morris-Lecar example builds a small bifurcation diagram (rest states, limit cycles, a fold of cycles, the curves of folds and Hopf points in two parameters, and one trajectory), saves it to a session file, replays every run and opens the result in the phase-plane app:

```matlab
r = morris_lecar_session_example(Open = true);
```

To work with your own model, save this as `fold.ode`:

```
par a=-1
x'=a+x^2
init x=1
done
```

```matlab
m  = phasecont.Model("fold.ode");
eq = phasecont.equilibrium(m, -1);                 % a Point with Label "EP"
br = phasecont.continuation(m, eq, Free="a", Direction=1, ...
         MaxSteps=100, Bounds=[-5 5], Plot=true);
lp = br.points("LP");                              % the fold at a = 0, x = 0
lp.Data.coefficient                                % the normal form coefficient, 1
```

`continuation` blocks while it runs and polls the engine, first after 1 ms and then at growing intervals up to 50 ms. Ctrl+C cancels the run and frees it. It returns a `phasecont.Branch` that holds copies of the data, so it stays valid after the model is deleted. `Type` selects the problem: `"EP"` (the default), `"LC"` from a Hopf point, and `"LP"`, `"H"`, `"LPC"`, `"PD"`, `"NS"` or `"HOM"` with two free parameters. `help phasecont.continuation` lists the options. Two of its warnings are about the start: the point given as a Hopf point for cycles of an ODE model is not one (`phasecont:continuation:notHopf`), or the start lies outside `Bounds` and the branch has one point (`phasecont:continuation:startOutsideBounds`). A third, `phasecont:continuation:checkBranch`, says that a branch stopped with `StepTooSmall`, `Singular` or an error, or that `br.Warnings` holds a finding to read.

To run independent curves at the same time, pass each one as a cell of `continuation` arguments. Each job runs on its own engine thread, and the results come back in input order with the same bits as the calls in turn:

```matlab
brs = phasecont.continuationBatch({
    {m, eq, "Free", "a", "Direction",  1, "Bounds", [-5 5]}
    {m, eq, "Free", "a", "Direction", -1, "Bounds", [-5 5]}});
plot(brs{1}); hold on; plot(brs{2})
```

A batch gives each of those three warnings once, after all its runs, and says how many runs have it and names them.

`MaxConcurrent` caps the live runs and defaults to `maxNumCompThreads`. The ensemble and the cycle solver share one pool of worker threads, one per logical CPU. To use fewer, set `RAYON_NUM_THREADS` before you start MATLAB.

To keep MATLAB free while a continuation runs, use `phasecont.Run`. It takes the arguments of `phasecont.continuation`, returns at once, and `result` gives the same `Branch` bit for bit:

```matlab
r = phasecont.Run.continuation(m, eq, Free = "a", Direction = 1, MaxSteps = 100, Bounds = [-5 5]);
while ~r.isDone()
    pause(0.05)                                   % draw, wait for a click, or do other work
end
br = r.result();                                  % r.cancel() stops early; r.curve() gives the rows so far
```

`phasecont.Run.ensemble(m, x0, p, tspan, ...)` does the same for `phasecont.ensemble`. `simulate` stays blocking.

To look for every equilibrium in a box, pass a matrix of starts, one per column. The Newton solves run on several CPU threads in the engine, and the starts that reach the same point within `MergeTol` (default 1e-6) give one Point. Newton's method does not converge from every start, so the search can miss equilibria; a smaller box or more starts (a finer `Grid`) helps:

```matlab
[pts, raw] = phasecont.equilibria(m, linspace(-3, 3, 61));   % x = -1 and x = 1
raw.Group                                         % which Point each start reached, 0 if none
```

You can also give a box and let `equilibria` make the starts. `Window` is `[xlo xhi ylo yhi]`, a K-by-2 matrix for K free variables, or a struct with one `[lo hi]` per variable name. The starts are a grid over the box (`Grid` per axis; the default is 25 for one or two free variables, 9 for three, 5 for four and fewer above), the other variables sit at `At` (default: the model's initial state), and only points inside the box are returned. The model above has one variable, and the calls below name two, so they use a second model:

```matlab
m2  = phasecont.Model.fromEquations(["x' = y" "y' = x - x^3 - 0.2*y"], ...
          Params=struct(), Init=struct(x=0, y=0));
pts = phasecont.equilibria(m2, Window = [-3 3 -1 1]);                 % x and y free
pts = phasecont.equilibria(m2, Window = struct("x", [-3 3]), At = [0; 2]);  % starts have y = 2
```

To draw a phase portrait from a script, give the window as `[xmin xmax ymin ymax]`, one start per row and the length of the runs:

```matlab
m = phasecont.Model.fromEquations(["x' = y" "y' = -sin(x) - 0.2*y"], ...
    Init = struct(x = 2, y = 0));
fig = phasecont.phasePortrait(m, Window = [-4 4 -3 3], ...
    Start = [2 0; -3 2], T = 30);
```

For more control, open the plane without showing it, ask for the arrows and the nullclines, add a run and copy the plot into a figure of its own:

```matlab
m = phasecont.Model.fromEquations(["x' = y" "y' = -sin(x) - 0.2*y"], ...
    Init = struct(x = 2, y = 0));
app = phasecont.app.PhasePlane(m, Visible = "off");
app.setWindow([-4 4 -3 3]);                        % from saddle to saddle
app.showField(true);                              % the arrows
app.showNullclines(true);
app.addTrajectory(2, 0);                          % a run from x = 2, y = 0
fig = app.popOut();
fig.Visible = "on";
```

The figure is a plain copy of the plot, so `title(fig.CurrentAxes, "Damped pendulum")` and `exportgraphics(fig, "pendulum.png")` work on it. `delete(app)` closes the window and the copy with it, so save the picture first.

## `@` options

PhaseCont reads only a few of the `@` options in an `.ode` file, and only in the phase-plane app:

- `xp` and `yp` pick the variables on the two axes.
- `xlo`, `xhi`, `ylo` and `yhi` set the window. With `xp=t` they are the limits of a time plot and are not used.
- `total` fills in the integration length T, or on a map the number of iterates N. Without it the app runs an ODE with T = 20 and marks the box "(default)". A map that you type or open in the window gets N = 100, marked the same way; a window that a script opens with a map starts with N empty.

The app names `meth`, `dt`, `bound`, `t0`, `trans` and `njmp` in its notes and does not use them, since it always integrates with the Dormand-Prince 5(4) pair and starts at t = 0. On a map it iterates one step at a time and names `dt`, `bound`, `bounds`, `t0`, `trans`, `njmp` and any `meth` that does not start with `d`. `simulate`, `equilibrium`, `continuation` and `ensemble` read no `@` options. The first `simulate` call on a model that sets any of them warns once with the ID `phasecont:simulate:ignoredOption` and names them, and the result is the same as without them. The one exception is a `meth` value that starts with `d`, such as `meth=discrete`, which makes the model a map (see below) and gives no warning. Set the solver with the `RelTol`, `AbsTol`, `MaxSteps` and `Hmax` options of `simulate` instead.

## What the `.ode` reader refuses

`phasecont.Model` refuses a model that uses any of the constructs below. The error has the ID `phasecont:engine:model`, and its message quotes the statement or names the function.

| Construct | Used in XPPAUT for |
|---|---|
| `wiener`, `markov`, `ran`, `normal`, `poisson` | noise and random numbers (PhaseCont has no noise terms yet; XPPAUT runs them) |
| `global` | events that reset the state during a run (the message says the model is for simulation only) |
| `0=...`, `solv` | differential-algebraic equations |
| `volt`, `int{...}` | Volterra integral equations |
| `sum(...)of(...)` | sums over an index |
| `shift`, `del_shft` | variables picked by their position in the list |
| `special`, `export` | network functions and values passed to a DLL |
| `table` read from a file | tabulated data; a table given by a formula (`table h % 51 0 1 t^2`) works |

A `bndry` or `bdry` line, a `hom_bcs` line and an `options` file line add nothing to the equations, so `phasecont.Model` loads the model without them. An option file is not read.

The reader also stops with an error on these files:

- A file whose first line starts with a number is in the old XPPAUT format. Convert it to the current format.
- A file that has both ODE lines (`x'=`) and map lines (`x(t+1)=`).
- A file with `#include`. MATLAB passes the model to the engine as text, so the included file cannot be found. Paste its lines into the model instead.
- A file with more than 100000 lines that hold a statement or a comment (ODE0079), or more than 2000000 tokens, counting each name, number, operator and comment line as one (ODE0080). Lines after `done` do not refuse the model. These limits bound the memory a load takes.

An `only` line is read. It picks the columns of `TR.Output` that `simulate` returns, and `continuation` ignores it with a warning.

Some lines load and do nothing. Active comments (lines that start with `"`) give the warning `phasecont:model:parseWarning`, and `set` blocks are not applied: `m.Sets` lists them.

A delay model, one that calls `delay(x, tau)`, loads and runs in `continuation` (equilibria, Hopf curves and cycles from a Hopf point). `simulate`, `equilibrium` and `ensemble` refuse it with the error `phasecont:engine:badArg`.

## Maps

A map is a file of `x(t+1)=...` lines, or of `x'=...` lines with `@ meth=discrete`, which XPPAUT also iterates as a map. `Model.IsMap` is true for a map, and `simulate` iterates it. Save this as `logistic.ode`:

```
par r=2.5
x(t+1)=r*x*(1-x)
init x=0.1
done
```

```matlab
m  = phasecont.Model("logistic.ode");
tr = phasecont.simulate(m, 0.1, [0 50]);   % rows for n = 0, 1, ..., 50
plot(tr)                                    % the iterates, drawn as dots
```

For a map, `TSPAN` is `[n0 n1]`, two integers with `n0 < n1`, and `t` inside the right-hand side is the iterate index n. One run gives at most 1000000 iterates. `RelTol`, `AbsTol`, `MaxSteps` and `Hmax` do not apply and raise `phasecont:simulate:mapOption`. A value that is not finite stops the run early with a warning and keeps the iterates up to that point.

`equilibrium` on a map solves F(x) = x, and `Eigenvalues` holds the multipliers, the eigenvalues of the Jacobian of F. The `Stable` property of the Point is true when every multiplier has modulus below 1. `continuation` with Type `"EP"` follows the fixed points in one parameter:

```matlab
eq = phasecont.equilibrium(m, 0.6);                % x = 0.6, multiplier -0.5
br = phasecont.continuation(m, eq, Free = "r", Direction = 1, Bounds = [2 3.5]);
br.points("PD")                                    % r = 3, x = 2/3
```

On a map, `Tests` has the four columns `[LP BP PD NS]`, `Stable` is true where every multiplier has modulus below 1, and `Detect` takes a subset of `["LP" "BP" "PD" "NS"]`, all four by default. `Data.coefficient` holds the fold coefficient at an LP point, the period-doubling coefficient b at a PD point (b > 0 is supercritical) and the Neimark-Sacker coefficient d at an NS point (d < 0 is supercritical). An NS point also has the angle θ of its multipliers e^{±iθ} in `Data.values.theta`. `ensemble` iterates a map too (see [Test your GPU](#test-your-gpu)). `Model.rhs` evaluates the right-hand side of a map.

`continuation` with Type `"LP"`, `"PD"` or `"NS"` and two free parameters follows the curve of fixed points with a multiplier 1, a multiplier -1 or a pair of multipliers e^{±iθ}, from an LP, PD or NS point of a branch. Save this as `henon.ode`:

```
par a=0.2, b=0.3
x(t+1)=1-a*x^2+y
y(t+1)=b*x
init x=1.09, y=0.33
done
```

```matlab
m   = phasecont.Model("henon.ode");
eq  = phasecont.equilibrium(m, [1.09 0.33]);
br  = phasecont.continuation(m, eq, Free = "a", Direction = 1, Bounds = [-1 0.5]);
pd  = br.points("PD");                              % a = 3(1 - b)^2/4 = 0.3675
pdc = phasecont.continuation(m, pd, Type = "PD", Free = ["a" "b"], Bounds = [0.1 0.6]);
```

On these curves `Bounds` bound the second free parameter, b here. The Branch has `Type` `"LP"`, `"PD"` or `"NS"`, `U` the fixed point, `Alpha` the two parameters, `Eigenvalues` the multipliers and `Stable` false, since a multiplier lies on the unit circle. An NS curve also has `Kappa`, the cosine of θ. The curves label their codim-2 points: LPPD, LPNS, CP and R1 on an LP curve; LPPD, PDNS, GPD and R2 on a PD curve; and R1 to R4, LPNS, PDNS, NSNS and CH on an NS curve. They are labels only, and their `Data.coefficient` is NaN. `Detect`, `Switch`, `Var`, `NTST`, `NCOL` and `MeshAdapt` are refused, as on the LP curve of an ODE. Types `"H"`, `"LC"`, `"LPC"` and `"HOM"` on a map raise `phasecont:engine:unsupportedModel`.

`Iterate = k` on `equilibrium` and `continuation` puts F^k, the k-th iterate of the map, in place of F, so the run finds and follows period-k points, and `Branch.Iterate` holds k. `Switch = "PD1"` on an EP run of a map returns two branches: the branch at iterate k, and the branch at iterate 2k that starts at the first PD point of the first branch. A run with Type `"EP"` from a PD point at iterate k also starts the branch at iterate 2k. An LP, PD or NS curve runs at the iterate of the special point it starts from. `Iterate` on an ODE or a delay model, and an `Iterate` on a curve that differs from that of its special point, raise `phasecont:model:badOption`. PhaseCont does not check the least period, so a solve with `Iterate = 2` can converge to a fixed point of F.

```matlab
m   = phasecont.Model("logistic.ode");
eq  = phasecont.equilibrium(m, 0.6);
brs = phasecont.continuation(m, eq, Free = "r", Direction = 1, Bounds = [2 3.6], Switch = "PD1");
brs(2).Iterate                                      % 2
brs(2).points("PD")                                 % r = 1 + sqrt(6)
p   = phasecont.equilibrium(m, 0.8, Params = struct(r = 3.2), Iterate = 2);   % x = 0.7995, multiplier 0.16
```

Sessions save and replay iterations, branches and curves of fixed points, and runs at any iterate.

`phasecont.app.PhasePlane` shows a map too. On a map with two or more variables, a click iterates it N times (the T field is labeled N) and draws the iterates as dots, a click in mode "Equilibrium" marks the fixed point as stable when every multiplier has modulus below 1, and the nullcline of a variable is the curve where the map leaves that variable unchanged. A map is iterated forward only and has no direction field. On a map with one variable that does not use `t`, the app opens a cobweb view: the graph y = F(x), the diagonal y = x and the staircase of each run. `phasecont.cobweb` draws the same plot in any axes:

```matlab
m = phasecont.Model("logistic.ode");
h = phasecont.cobweb(m, 0.1, 10);                 % 10 iterates from x = 0.1
```

## Models without an `.ode` file

Every route below writes `.ode` text and builds the model from it, so sessions, continuation and the phase-plane app work the same way. In the calls below nothing is defaulted: a missing initial value or parameter value raises an error that names it. The model editor and the Model panel of Studio also take a model without initial values, and what needs one there asks for it by name.

Equation text, with the parameters and initial values in structs:

```matlab
m = phasecont.Model.fromEquations(["x' = y" "dy/dt = -x - c*y"], ...
        Params=struct(c=0.1), Init=struct(x=1, y=0));
```

A table (or a struct) per part:

```matlab
states = table(["x"; "y"], ["y"; "-x - c*y"], [1; 0], VariableNames=["Name" "Rhs" "Init"]);
params = table("c", 0.1, VariableNames=["Name" "Value"]);
m = phasecont.Model.fromTable(States=states, Params=params);
```

A function handle or a function file. PhaseCont reads the text of the function and never calls it. It translates arithmetic, indexing, vectors of known length, the usual math functions, `if` statements, `for` loops whose range it can read, and calls to your own functions and anonymous functions. Some constructs raise `phasecont:import:unsupported` with the position: a matrix product, `return` inside a loop whose trip count depends on the state, a nested function. A `while` loop or a `for` loop whose trip count depends on the state, `t` or a parameter becomes `.ode` recursive functions (no AOT C or GPU route; see docs/SPEC.md). Their derivatives are those of the trips the loop takes, not of the limit it approaches, so a loop that stops on a tolerance can give a poor or zero derivative and wrong eigenvalues. Give such an iteration a fixed number of trips. A translation that grows past its limits (10 000 loop trips, 24 nested calls, an accumulation of about 500 trips, a formula 150 deep) raises `phasecont:import:tooLarge`. A captured number is a constant. Pass `CapturedAsParams=true` to make it a parameter you can vary in continuation.

The calls below also read a function file. Save this as `pendulum.m` first:

```matlab
function dx = pendulum(t, x, p)
dx = [x(2); -sin(x(1)) - p(1)*x(2)];
end
```

Then run:

```matlab
m = phasecont.Model.fromFunction(@(t, x, p) [x(2); -x(1) - p(1)*x(2)], ...
        Init=[1; 0], Params=struct(c=0.1));
m = phasecont.Model.fromFile("pendulum.m", Init=[1; 0], Params=struct(c=0.1));

k = 0.3;
m = phasecont.Model.fromFunction(@(t, x) -k*x(1), Init=1, CapturedAsParams=true);
m.Parameters   % "k"
```

An SBML file (level 2 or 3: species, parameters, compartments, reactions, rate rules and assignment rules). These are refused by name: events, function definitions, initial assignments, algebraic rules, conversion factors, stoichiometry math, a `denominator` on a species reference, compartments with 0 spatial dimensions, reactions marked fast, rules that change a compartment size or a stoichiometry, packages marked required, and in the math `delay`, `rateOf`, `avogadro`, `infinity`, `notanumber`, a `piecewise` without `otherwise`, chained comparisons, `xor`, `implies`, `max`, `min`, `factorial`, `quotient`, `rem`, the inverse hyperbolic functions, `arcsec`, `arccsc`, `arccot` and any other operator or symbol that the reader does not translate. To try it, save this as `decay.xml`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<sbml xmlns="http://www.sbml.org/sbml/level3/version1/core" level="3" version="1">
  <model id="decay">
    <listOfCompartments>
      <compartment id="cell" size="1" constant="true"/>
    </listOfCompartments>
    <listOfSpecies>
      <species id="A" compartment="cell" initialConcentration="1"
               hasOnlySubstanceUnits="false" boundaryCondition="false" constant="false"/>
    </listOfSpecies>
    <listOfParameters>
      <parameter id="k" value="0.5" constant="true"/>
    </listOfParameters>
    <listOfReactions>
      <reaction id="r1" reversible="false">
        <listOfReactants>
          <speciesReference species="A" stoichiometry="1" constant="true"/>
        </listOfReactants>
        <kineticLaw>
          <math xmlns="http://www.w3.org/1998/Math/MathML">
            <apply><times/><ci>k</ci><ci>A</ci><ci>cell</ci></apply>
          </math>
        </kineticLaw>
      </reaction>
    </listOfReactions>
  </model>
</sbml>
```

```matlab
m = phasecont.Model.fromFile("decay.xml");
```

The model editor has a tab for equations, a tab for a table and a tab for `.ode` text. It lists each error with its line and column, opens `.ode`, SBML and `.m` files, and opens the last good model in the phase-plane app:

```matlab
app = phasecont.app.ModelEditor;
```

## Test your GPU

An ensemble runs many trajectories of one model at once, for a grid of start states or parameter sets. It does not speed up a single run or a continuation. Those stay on the CPU in double precision.

On a map, `ensemble` iterates each member, one iterate per unit of time, and `t` inside the model is the iterate index. `TSPAN` is `[n0 n1]` or `[n0 s1 ... n1]`, increasing whole numbers with `n1 - n0` at most 4294967295, and in single precision every entry must be at most 2^24 in magnitude and two neighboring entries at most 2^24 apart. `Precision` is the only required option. `Dt`, `Rtol`, `Atol`, `Hmax` and `MaxSteps` raise `phasecont:ensemble:mapOption`. A member stops early only with `Status` `"bounds"`, `"notFinite"` or, when the model calls a recursive function deeper than the cap, `"recursionDepth"`, and its states at the times after `TReached` are NaN. With `logistic.ode` from the map section, this iterates 1000 start states at r = 3.7 and records them at n = 100 and n = 200:

```matlab
m = phasecont.Model("logistic.ode");
r = phasecont.ensemble(m, linspace(0.1, 0.9, 1000), 3.7, [0 100 200], ...
        Backend="auto", Precision="single");
```

The ensemble engine has backends for the CPU, for CUDA (NVIDIA, through NVRTC), for OpenCL (NVIDIA, AMD and Intel) and for Metal (Apple GPUs, single precision only). `Backend="auto"` takes the first of CUDA, OpenCL and Metal that has a device for the `Precision`, and the CPU when none has (on macOS: Metal, then OpenCL, then the CPU). A GPU that cannot compile the model is skipped with the warning `phasecont:ensemble:gpuSkipped`, and the next one runs it. A named `Backend` keeps the error. The CUDA and OpenCL backends have run on an NVIDIA RTX 5060 (2026-11-07), and the OpenCL backend on an Intel Arc 140T (2026-11-08, again on 2026-11-10 through MATLAB and the command line tool). The self-test below passed on both in single and double precision. No AMD device has run. The Metal backend has run only on the virtual GPU of GitHub's hosted macOS runners (Apple silicon and Intel), on macOS 15 and 26, never on Apple hardware and never on macOS 14, which the Mac libraries also support, so a run on an AMD card or a Mac is the first real check. Run these in order:

1. List what the engine finds:

   ```matlab
   [devices, backends] = phasecont.gpuDevices()
   ```

   `devices` has one row per device, and `backends` says why a backend is unavailable (for example no driver, or no NVRTC for CUDA). A missing library only changes that backend's state. CUDA needs NVRTC, which MATLAB ships and a CUDA toolkit also provides. Without it, an NVIDIA GPU runs through OpenCL.

2. Run the self-test on one device. It compares small ensembles with closed-form solutions and checks that a repeated run and a smaller run give the same numbers. `Precision` has no default:

   ```matlab
   s = phasecont.gpuSelfTest(Backend="opencl", Device=0, Precision="single")
   s.Checks
   ```

   `s.Pass` is true when all four checks pass. The thresholds are the test's own and not a general accuracy claim.

3. Run an ensemble and check a member in double precision. A single-precision result is labeled and is for screening. `refine` runs members again on the CPU in double precision, and only that result may feed continuation. This takes a damped oscillator and 100 start states, one per column of `X0`:

   ```matlab
   m  = phasecont.Model.fromEquations(["x' = y" "y' = -x - c*y"], ...
            Params=struct(c=0.1), Init=struct(x=1, y=0));
   X0 = [linspace(-2, 2, 100); zeros(1, 100)];
   r = phasecont.ensemble(m, X0, [], [0 50], Backend="auto", Precision="single", ...
           Rtol=1e-4, Atol=1e-6);
   r.Label
   f64 = r.refine(3);
   ```

4. From a shell, the command line tool gives the same answers and runs the full tiers. The installed toolbox does not include it, so this step needs a source checkout and Rust (see [Build from source](#build-from-source)). It exits with 0 on a pass, 1 on a failure and 3 when the backend or device does not exist (which is not a pass):

   ```sh
   cargo build --release -p pc-cli
   target/release/pc-cli gpu list
   target/release/pc-cli gpu selftest --backend opencl --device 0 --precision single
   target/release/pc-cli ensemble --bench
   ```

5. Run the test suites so that a missing GPU fails instead of skipping. Without the variable, a GPU test with no device prints `SKIPPED: no <backend> device` and passes. On WSL, `scripts/matlab-win` adds the name to `WSLENV`, so the variable reaches Windows MATLAB:

   ```sh
   PC_REQUIRE_GPU=cuda,opencl cargo test -p pc-ensemble
   PC_REQUIRE_GPU=cuda,opencl scripts/matlab-win "buildtool test"
   ```

If you have an AMD or Apple GPU, the most useful report comes from one command. Build `pc-cli` (`cargo build --release -p pc-cli`), then run this from the repo root:

```sh
scripts/gpu-report
```

It lists the devices, runs the self-test on every GPU it finds in single precision (and in double precision where the device has it), and writes `gpu-report-<date>.txt`. The file holds device names, driver strings, the OS name and the self-test output. In the error text of the self-tests, the script replaces the home and temp folders, other file paths and the user and host names that it recognises. That is a best effort and it can miss some, and the JSON blocks are not filtered, so read the file before you post it. Attach it to a new "GPU report" issue. The script exits with 0 when every self-test that ran passed, 1 when one failed and 2 when `pc-cli` is missing. To use another binary, pass `--cli PATH`, and `--out FILE` sets the file name. By hand, the same data is the output of `pc-cli gpu list` and of `pc-cli gpu selftest --backend opencl --precision single` (`--backend metal` on a Mac). AMD runs through OpenCL, and nobody has run it on AMD hardware yet. Nobody has run the Metal backend on a physical Mac yet either.

## LaTeX figures and tables

PhaseCont writes a branch as a pgfplots figure and its special points as a booktabs table. The text comes from the engine, so the same branch always gives the same LaTeX. To compile a document you need `latexmk` from TeX Live or MiKTeX. PhaseCont does not ship a TeX distribution and has not been tested with MiKTeX.

Your document needs these lines in its preamble:

```latex
\usepackage{pgfplots}
\pgfplotsset{compat=1.18}
\usepackage{booktabs}
```

Build a figure from a branch, then render it. `Digits` counts significant digits, from 1 to 17, and has no default, so the call raises `phasecont:latex:missingDigits` without it:

```matlab
fig = phasecont.latex.figureFromBranch(br, Var = "x", Title = "Equilibria");
r = phasecont.latex.pgfplots(fig, Digits = 6, Folder = "paper");
```

`r.Tex` holds the text and `paper/figure.tex` holds the same text, ready for `\input{figure}`. Stable runs are solid, unstable runs are dashed, the cycles of a delay model are dotted and each special point has a mark and a label. The points are written into the `.tex` file. Pass `Data = "external"` to write one `.dat` table per series next to it instead. Edit the fields of `fig` (`XLabel`, `YLabel`, `Title`) before you render to rename the axes.

The special points of a branch come out as a table the same way:

```matlab
t = phasecont.latex.specialTable(br, Digits = 4, Folder = "paper");
```

Both calls take `Standalone = true`, which adds a preamble so the file compiles on its own. To compile it, pass the text to `build`:

```matlab
r = phasecont.latex.pgfplots(fig, Digits = 6, Standalone = true);
b = phasecont.latex.build(r.Tex, Files = r.Files);
```

`b.Ok` is true when a PDF came out, `b.Pdf` is its path, and `b.Errors` lists each TeX error with its line. A TeX error does not raise, and a missing `latexmk` raises `phasecont:latex:engineNotFound`. `build` writes the document to a new folder under `tempdir`, runs `latexmk` there with shell escape off, and leaves the folder in place. By default it sets no time limit, so a document that never ends keeps MATLAB waiting until you press Ctrl-C, which stops `latexmk` and the TeX programs it started. Pass `Timeout = 60` to stop them after 60 seconds, and `b.TimedOut` is then true. `build` runs `latexmk` through the JVM of MATLAB, and on Windows it finds a `latexmk.cmd` wrapper through `PATHEXT`. When the JVM cannot start `latexmk` (MATLAB started with `-nojvm`, for example), a finite `Timeout` warns with `phasecont:latex:noTimeout` and `latexmk` runs with no limit. With `Inf` the same fallback is silent, and Ctrl-C does not stop it.

The editor opens with:

```matlab
app = phasecont.app.LatexStudio;
```

Type or open a `.tex` file, enter `Digits`, pick a branch variable from the workspace and press Insert figure or Insert table. Compile runs `latexmk` and lists the errors. Selecting one shows the lines around it with the error line marked. Open PDF hands the file to your system viewer. The window does not respond while a compile runs. There is no time limit by default, so a document that never ends blocks the window until you press Ctrl-C in the MATLAB window. Set one with `phasecont.app.LatexStudio(Timeout = 60)`.

The command line renders the same text from a JSON file. The format is in `docs/SPEC.md`, section 13:

```sh
cargo run -p pc-cli -- latex pgfplots figure.json --standalone --out figure.tex
```

## Build from source

You need this only to change PhaseCont itself.

1. Install MATLAB R2026b, Rust 1.99.1 and a C compiler that `mex` supports (`mex -setup C`).
2. Clone the repo:

   ```sh
   git clone https://github.com/Nub04/phasecont.git
   cd phasecont
   ```

3. From the repo root in MATLAB, build the engine and the gateway and run the tests:

   ```matlab
   buildtool cargo mex test
   ```

   - `cargo` builds the engine library (`pckern`) and copies it to the binary folder named in `tests/+fixtures/binFolder.m`.
   - `mex` builds the gateway next to it.
   - `test` runs the `matlab.unittest` suites in `tests/`.

4. Optionally, build a package for this platform, `build/PhaseCont-<version>-<arch>.mltbx`:

   ```matlab
   buildtool package
   ```

On Windows the repo is built from WSL, with the MinGW cross compiler and the Windows Rust std (see `docs/ENVIRONMENT.md`). From WSL, run the same commands through the wrapper, which converts paths and starts Windows MATLAB:

```sh
scripts/matlab-win "buildtool cargo mex test"
```

If a MATLAB session still has the engine library loaded, the copy fails. Close that session and run the task again.

## VS Code extension

`editors/vscode` holds a VS Code extension for `.ode` files: syntax highlighting, and diagnostics, hover, completion, go to definition and an outline from `pc-lsp`, a language server that runs the PhaseCont parser. There is no Marketplace listing yet. To try it from a checkout:

```sh
cargo build --release -p pc-lsp
mkdir -p editors/vscode/server/linux-x64
cp target/release/pc-lsp editors/vscode/server/linux-x64/
cd editors/vscode
npm ci --ignore-scripts
npm test
npm run bundle
```

Then open `editors/vscode` in VS Code and press F5. On Windows and macOS use the folder `server/win32-x64` (`pc-lsp.exe`), `server/darwin-arm64` or `server/darwin-x64`, or set `phasecont.server.path` to the binary. `editors/vscode/README.md` lists the features and settings.

To build an installable package for the platform of the server you copied, run this in `editors/vscode`, with `<platform>` set to `linux-x64`, `win32-x64`, `darwin-arm64` or `darwin-x64`:

```sh
npm run package -- --target <platform>
code --install-extension phasecont-ode-<platform>-0.1.0.vsix
```

`npm run package` calls `vsce`, which is a build tool only. It never goes into the `.vsix`, and the `.vsix` holds `dist/extension.js`, the server binary and the manifest files, with no `node_modules`.

## Checks

Before a commit:

```sh
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
cargo deny check
```

`pc-cli` is a headless tool for the same engine. For example, `target/debug/pc-cli parse FILE` parses a model and prints its diagnostics, and `pc-cli session replay FILE` replays a session file.

`pc-cli` limits `#include`, and the `model` key of a `dde-*` problem file, to the folder tree of the top file (the problem file for `dde-*`), judged by canonical path so `..` and symbolic links cannot leave it; `--allow-outside-includes` lifts the limit. Files inside the tree stay readable, so run `pc-cli` on an untrusted `.ode` file from its own folder, with nothing else you care about under that folder. On Windows, the part of a model or include path that the file supplies must stay on local drives and cannot traverse reparse points below the including file's folder; the folder of the including file itself is not checked. The MATLAB toolbox refuses `#include`. `pc-cli` reads at most 16 MiB of a model file, at most 16 MiB of any one included file and at most 16 MiB of included files in all (error ODE0072), and refuses an included file that is not a regular file, such as a named pipe or a device (tested on Unix only).

## Layout

| Path | Content |
|---|---|
| `crates/pc-ode` | lexer, parser, AST, diagnostics, `.ode` writer |
| `crates/pc-ir` | expression DAG and symbolic differentiation |
| `crates/pc-jit` | Cranelift lowering of the right-hand side and its derivatives |
| `crates/pc-codegen` | emitters for C (the optional AOT path), CUDA C, OpenCL C and Metal Shading Language |
| `crates/pc-linalg` | bordered solvers, condensation and Floquet multipliers |
| `crates/pc-engine` | continuation core and problem types |
| `crates/pc-ensemble` | ensembles on the CPU and on GPUs, and the GPU self-test |
| `crates/pc-import` | MATLAB functions and SBML files to `.ode` text |
| `crates/pc-latex` | pgfplots figures and booktabs tables |
| `crates/pc-ffi` | C ABI, handle registry, panic barrier |
| `crates/pc-cli` | headless runner |
| `crates/pc-lsp` | language server for `.ode` files |
| `editors/vscode` | VS Code extension (TypeScript client) |
| `mex/` | the MEX gateway (C) |
| `toolbox/+phasecont` | MATLAB API and the phase-plane app |
| `toolbox/examples` | the examples above |
| `tests/` | `matlab.unittest` suites |
| `references/` | oracle values for regression tests |
| `docs/` | `SPEC.md`, `STATUS.md`, `ENVIRONMENT.md`, `spikes.md` |

The technical spec is `docs/SPEC.md`. Section 10 describes the C ABI, section 11 the MATLAB API and section 12 the build and release jobs. `docs/STATUS.md` lists what is done and the known limits.

## Licensing

PhaseCont is licensed under Apache-2.0 (see `LICENSE`). Third-party Rust dependencies must be MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, Zlib or Unicode-3.0, and `cargo deny check licenses` enforces that. The package ships the license text of every crate linked into the engine, and the notices of the Rust standard library and the MinGW-w64 runtime that are linked in with them, in `THIRD_PARTY_LICENSES.txt`. Ported code is listed in `THIRD_PARTY_NOTICES.md`. The project does not use or copy MatCont.
