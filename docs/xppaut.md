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
| Initial conds, Range | The **Ensemble** tab on **Diagram and runs** takes a grid of start states. Over a parameter it ranges only for a map (**Orbit diagram**); drag a parameter slider, or press **+ Case** to keep a set of parameter values. |
| Initial conds, mIce | Click several times, or press **Fill** for a grid of starts. |
| Initial conds, Backward | **Backward** runs both ways in time. The list **Direction** (under **More**) also has Backward alone. |
| Initial conds, Last, Shift, sHoot, File, formUla, DAE guess | No counterpart. |
| Continue | **Continue** beside **Run** goes on with the last runs over another T. |
| Nullclines | **Nullclines**. |
| Nullclines, Freeze | **Hold** (under **More**) keeps a faded copy of the nullclines and runs while a parameter changes. |
| Nullclines, Save | No counterpart. **Copy as script** writes the nullclines and arrows of a two-variable ODE. |
| Dir.field/flow, Scaled Dir. Fld | **Arrows**: all arrows have one length. |
| Dir.field/flow, Direction fields (length shows speed) | No counterpart: **Arrows** shows the direction only. |
| Dir.field/flow, Flow | **Fill** starts runs from a grid. |
| Dir.field/flow, Colorize | No counterpart. |
| Window/zoom, Window | Open **More** and type the from and to values of x and y. |
| Window/zoom, Zoom in, Zoom Out | The wheel over the plot. A right or middle drag moves the window. |
| Window/zoom, Fit | **Fit**. |
| phAse space (periodic variables) | **Angle x, y** under **More** draws a variable as an angle when its equations repeat every 2 pi. Other periods have no counterpart. |
| Kinescope | No counterpart. |
| Graphic stuff, Add curve | The **Time** tab draws against t the variables and aux quantities that you pick in the list **Variables**. |
| Graphic stuff, Postscript | **Save picture** under **More** writes a png, pdf or jpg file. **Export LaTeX** writes the bifurcation diagram. |
| Graphic stuff, Freeze, key | **Hold** under **More**. Runs stay until **Clear** or **Reset**. |
| Graphic stuff, aXes opts, Colormap | **Pop out** and use the figure tools of MATLAB. |
| Graphic stuff, expOrt | **Export numbers** on the **Time** tab writes the runs to a CSV file or the workspace. |
| nUmerics, Total | T under the plot. |
| nUmerics, Start time, tRansient, Dt, Method, Bounds, nOut | No counterpart in the window: it integrates with Dormand-Prince 5(4) and says which `@` settings of the file it ignores. |
| nUmerics, Poincare map | **Section** under **More** marks where the runs cross a value of a variable, or once every period. |
| nUmerics, the other settings | The most steps of a run is **Max steps** under **More**. |
| File, Prt info | The **Source** tab shows the file. |
| File, Write set, Read set | **Save session** (Ctrl+S) and **Open** (Ctrl+O). XPPAUT `.set` files are not read. |
| File, Get par set | A `set` line of the file is a button after **+ Case**, labeled `Set:` and the name of the set. |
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
| Sing pts, Range | With no point picked in the **Points** list, the **Diagram** button of a parameter slider follows all equilibria in the window; with a point picked, it follows that one. For one, you can also use a run of type EP on the **Run** tab. |
| Sing pts, invariant manifolds | Click the saddle, then press **Manifolds** under **More**. |
| Viewaxes | **More**: the x axis, y axis and z axis lists. The **3D** tab shows the 3D view. |
| Array plots, animation | No counterpart. |
| Xi vs t | The **Time** tab. |
| Restore | Not needed: the picture redraws itself. |
| 3d params | Drag the 3D view to turn it. |
| Bndry val | No general boundary value solver. A cycle is a run of type LC from a Hopf point. |
| Data Browser | No counterpart as a window. **Export numbers** writes the runs or branches, and `toTable` gives a table in MATLAB. |
| Delay window, BC window, Equations window | No counterpart. The equations stand above the plot. PhaseCont does not integrate a delay equation; it continues the equilibria, Hopf curves and cycles of one on the **Run** tab. |

## AUTO

AUTO's window is the **Diagram and runs** tab. The **Diagram** panel has the
picture; the **Run** tab under it starts a run. In a wide window there is no
such tab: the **Diagram**, **Run** and **Ensemble** panels stand beside the
plane.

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
| Axes, Period, Frequency | The list **y axis** has period and frequency when the diagram holds cycles. |
| Axes, Average | No counterpart. |
| Axes, Two par | The list beside **y axis** shows the parameter plane of a curve. |
| Numerics, Ntst, Ncol | **NTST** and **NCOL**. |
| Numerics, Nmax | **Steps**. |
| Numerics, Ds, Dsmin, Dsmax | **More**: `H0`, `Hmin`, `Hmax`. |
| Numerics, Par Min, Par Max | **From** and **To**. |
| Numerics, Npr, Norm Min, Norm Max | No counterpart. |
| Usr period (user points) | **Marks** puts a diamond on each branch where it passes a parameter value that you type. The run computes no point there. |
| Clear | **Clear** above the diagram. |
| reDraw | Not needed. |
| ABORT | **Cancel**. |
| File, Import orbit | **From run** starts a branch of cycles from the last run of the plane. |

Point labels: AUTO's HB is H here, TR is NS. LP, BP, PD and EP keep their names.
