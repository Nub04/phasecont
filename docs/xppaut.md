# Coming from XPPAUT

This page says where the XPPAUT menus are in `phasecont.app.Studio`. The names on
the left are XPPAUT's menu names. Names in **bold** are labels in the PhaseCont
window. Where PhaseCont has no counterpart, the table says so.

PhaseCont reads the `.ode` file itself. **Open file** (on the **Workspace** tab,
under **Model**) reads one, **Open in plane** draws it, and **Examples and recent**
in the toolbar lists the built-in examples and the files you opened last. The
toolbar button **Open** opens a saved session or a model file.

## Main menu

| XPPAUT | In PhaseCont |
|---|---|
| Initial conds, Go | **Run** under the plot, from the values in the boxes beside it. F5 does the same. |
| Initial conds, Mouse | Click in the plot. Each click is a run. |
| Initial conds, New and the initial data window | Type the start values in the boxes under the plot. |
| Initial conds, Old | **Run** again. It takes the values in the boxes, which a click does not change. |
| Initial conds, Range | The **Ensemble** tab on **Diagram and runs** takes a grid of start states. It does not range over a parameter; drag a parameter slider, or press **+ Case** to keep a set of parameter values. |
| Initial conds, mIce | Click several times, or press **Fill** for a grid of starts. |
| Initial conds, Backward | **Backward** runs both ways in time. The list **Direction** (under **More**) also has Backward alone. |
| Initial conds, Last, Shift, sHoot, File, formUla, DAE guess | No counterpart. |
| Continue | Make T longer (type it, or press **x2**). The runs are computed again from their starts to the new time. |
| Nullclines | **Nullclines**. |
| Nullclines, Freeze, Save | No counterpart. **Pop out** copies the picture into a figure of its own, and **Copy as script** writes the nullclines and arrows of a two-variable ODE. |
| Dir.field/flow, Scaled Dir. Fld | **Arrows**: all arrows have one length. |
| Dir.field/flow, Direction fields (length shows speed) | No counterpart: **Arrows** shows the direction only. |
| Dir.field/flow, Flow | **Fill** starts runs from a grid. |
| Dir.field/flow, Colorize | No counterpart. |
| Window/zoom, Window | Open **More** and type the from and to values of x and y. |
| Window/zoom, Zoom in, Zoom Out | The wheel over the plot. A right or middle drag moves the window. |
| Window/zoom, Fit | **Fit**. |
| phAse space (periodic variables) | No counterpart. |
| Kinescope | No counterpart. |
| Graphic stuff, Add curve | The **Time** tab draws against t the variables that you pick in the list **Variables**. |
| Graphic stuff, Postscript | **Pop out**, then save the figure with MATLAB. **Export LaTeX** writes the bifurcation diagram. |
| Graphic stuff, Freeze, key | No frozen curves. Runs stay until **Clear** or **Reset**. |
| Graphic stuff, aXes opts, Colormap | **Pop out** and use the figure tools of MATLAB. |
| Graphic stuff, expOrt | **Copy as script**, then run the script: `trajectories{k}.T` and `trajectories{k}.X` hold the numbers. |
| nUmerics, Total | T under the plot. |
| nUmerics, Start time, tRansient, Dt, Method, Bounds, nOut | No counterpart in the window: it integrates with Dormand-Prince 5(4) and says which `@` settings of the file it ignores. |
| nUmerics, the other settings | The most steps of a run is **Max steps** under **More**. |
| File, Prt info | The **Source** tab shows the file. |
| File, Write set, Read set | **Save session** (Ctrl+S) and **Open** (Ctrl+O). XPPAUT `.set` files are not read. |
| File, Get par set | A `set` line of the file is a button in front of **+ Case**. |
| File, Edit, RHS and Functions | Change the text on the **Source** tab (or the **Equations** tab), then press **Check** and **Open in plane**. |
| File, Edit, Save as | **Save as .ode**. |
| File, Edit, Load DLL | No counterpart. PhaseCont compiles the model itself. |
| File, Calculator | The MATLAB Command Window: `m = phasecont.Model.fromFile("model.ode")`, then `m.rhs(x)`. |
| File, Quit | Close the window. |
| File, Auto | The **Diagram and runs** tab. See below. |
| File, Bell, C-Hints, Transpose, tIps, Save info | No counterpart. |
| Parameters and the parameter window | The **Parameters** table and the sliders under the buttons. **Reset** puts the values back as the model opened. |
| Erase | **Clear**. F8 removes the last run, Shift+F8 brings it back. |
| Make window | **Pop out** makes a copy of the picture. |
| Text etc | No counterpart. **Pop out** and use the figure tools of MATLAB. |
| Sing pts, Go | Tick **Find equilibria** (under **More**): it searches from a grid of starts and marks each one with its type. |
| Sing pts, Mouse | Under **More**, set **Click** to **Equilibrium** and click near the point. |
| Sing pts, Range | The **Diagram** button of a parameter slider, or a run of type EP on the **Run** tab. |
| Sing pts, invariant manifolds | No counterpart. To see them, turn **Backward** on and click close to the saddle. |
| Viewaxes | **More**: the x axis, y axis and z axis lists. The **3D** tab shows the 3D view. |
| Array plots, animation | No counterpart. |
| Xi vs t | The **Time** tab. |
| Restore | Not needed: the picture redraws itself. |
| 3d params | Drag the 3D view to turn it. |
| Bndry val | No general boundary value solver. A cycle is a run of type LC from a Hopf point. |
| Data Browser | No counterpart as a window. **Copy as script** and `toTable` on a branch give the numbers in MATLAB. |
| Delay window, BC window, Equations window | No counterpart. The equations stand above the plot. PhaseCont does not integrate a delay equation; it continues the equilibria, Hopf curves and cycles of one on the **Run** tab. |

## AUTO

AUTO's window is the **Diagram and runs** tab. The **Diagram** panel has the
picture; the **Run** tab under it starts a run.

| XPPAUT, AUTO | In PhaseCont |
|---|---|
| Grab | Click a point of the diagram. A labeled point (H, LP, BP) becomes the seed of the next run. **Use pick** takes the point picked in the **Points** list instead. |
| Parameter, main and 2nd | **Free** and **Free 2**. |
| Run (steady states) | **Type** EP, then **Start**. |
| Run (periodic from Hopf) | **Type** LC with an H point as the seed, then **Start**. |
| Run (two parameters) | **Type** LP, H, LPC, PD or NS with **Free 2**. |
| Run (branch switching at BP or BPC) | Click the point: **Switch** is filled. At a PD point of a cycle branch, **Type** LC gives the doubled cycle. |
| Axes, Hi and Norm | The list **y axis** above the diagram (a variable or norm). |
| Axes, hI-lo | A cycle branch draws the largest and the smallest value. |
| Axes, Period, Frequency, Average | No plot in the window. In MATLAB a cycle branch has `Period`. |
| Axes, Two par | The list beside **y axis** shows the parameter plane of a curve. |
| Numerics, Ntst, Ncol | **NTST** and **NCOL**. |
| Numerics, Nmax | **Steps**. |
| Numerics, Ds, Dsmin, Dsmax | **More**: `H0`, `Hmin`, `Hmax`. |
| Numerics, Par Min, Par Max | **From** and **To**. |
| Numerics, Npr, Norm Min, Norm Max | No counterpart. |
| Usr period (user points) | No counterpart. |
| Clear | **Clear** above the diagram. |
| reDraw | Not needed. |
| ABORT | **Cancel**. |
| File, Import orbit | No counterpart. |

Point labels: AUTO's HB is H here, TR is NS. LP, BP, PD and EP keep their names.
