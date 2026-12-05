# Token budget and no template copy in production loads (design)

Date: 2026-12-04. Branch `ode-load-memory`, at af13ddc.

Status:
- The owner approved all six decisions on 2026-12-04 (answers "1. working value, 2. ok thats fine, 3. ok, 4. OK, 5. OK, 6. ok"): the budget is 2,000,000 tokens, one budget per load, a 16 MiB read cap in `FsLoader`, Part 2, a cheaper refusal as a later step, and the cap error kept through the diagnostic caps. The build follows "Order and tests".
- Built on 2026-12-04: 0797708 (budget, steps 1 and 2), a41ddfe (MATLAB, step 3), dc8dc84 (Part 2, step 4). Decision 5, the cheaper refusal, was built on 2026-12-05 (see STATUS): a refused main file builds no statement and reads no include, so the later checks report nothing for it; an included file past a cap keeps its statements up to the stop. Results and measurements are in STATUS, "Token budget and no template copy". The numbers in the tables below are the measurements before the build.
- STATUS safety item 14 asks for a bound on parse memory.
- The advisor rulings of 2026-12-03 approved this work for planning (advisor ruling, not owner approval).
- The budget value was a working value until the owner confirmed it on 2026-12-04.
- A read-only review (two agents, one checking the numbers against the raw logs and one checking the code claims) found gaps in the first draft. The shapes in "Shapes the review added" and the corrections below come from it.

## Problem

The 100000-line cap (ODE0079) bounds files with many short lines. It does not bound memory, because one line can hold a long formula. STATUS ("Load memory, line cap and scan bit flags") measured 99000 lines of 80-term `aux` sums in 16 MiB of text at 6.4 GB. A refused allocation aborts the process, and `catch_unwind` does not catch an abort, so inside MATLAB it would end the MATLAB process.

The memory goes into the expression trees. Each token of a formula becomes about one node, and `pc_ode::load` holds the trees twice: once as the template (the parsed statements) and once as the expanded list. So a cap on tokens bounds the memory of a load. A cap on bytes does not, because short names and operators pack many tokens into few bytes.

## Measurements

Setup:
- Build and machine: `pc-cli` release build of af13ddc, on WSL2 Fedora with 15 GB RAM and 14 logical CPUs, with no other work running.
- Tools: peak memory is the maximum RSS from `/usr/bin/time`, in MiB. Time is the median of 5 runs. Peak memory varied by less than 1 MiB between runs.
- Token counts: from `pc_ode::lex`, counting every token except Newline and Eof.
- Files: each starts with `x'=-x` and `init x=1`, repeats the line shape below, and ends with `done`.
- Reproducibility: the generators (ad-hoc Python, not repository code), the two probe sources and the raw logs are kept outside the repository in `~/phasecont-wip/ode-safety-scan-2026-12-03/load-memory/token-budget-2026-12-04/` and are not committed. The shapes are described here so they can be rebuilt.

`pc-cli parse` on files that load with no errors:

| Line shape | Tokens | Text | Peak (MiB) | Time (s) |
|---|---|---|---|---|
| `aux aK=x+x+...+x`, 80 terms | 496,864 | 0.50 MiB | 202 | 0.19 |
| same | 993,718 | 0.99 MiB | 400 | 0.37 |
| same | 1,987,588 | 1.99 MiB | 795 | 0.72 |
| same | 3,975,328 | 3.99 MiB | 1585 | 1.49 |
| same, an 8-letter name in place of `x` | 1,987,592 | 8.54 MiB | 801 | 0.74 |
| same, `1` in place of `x` | 1,987,588 | 1.99 MiB | 734 | 0.65 |
| `aux aK=sin(x)+...`, 40 terms | 1,999,810 | 2.74 MiB | 510 | 0.54 |
| `par pK_0=1,...`, 30 entries | 1,999,930 | 5.31 MiB | 543 | 0.67 |
| same | 3,999,970 | 10.94 MiB | 1081 | 1.35 |
| `@ total=10,...`, 30 entries | 1,999,930 | 4.32 MiB | 299 | 0.31 |
| same | 3,999,970 | 8.65 MiB | 593 | 0.63 |
| one `aux` line, a balanced sum of 2^19 `x` | 2,097,162 | 2.00 MiB | 423 | 0.78 |
| same, 2^20 `x` | 4,194,314 | 4.00 MiB | 841 | 1.32 |

### Shapes the review added

The last two rows are 3 runs, and the include cases go through `FsLoader`, which only `pc-cli` and `pc-lsp` use.

| Shape | Tokens | Text | Peak (MiB) | Time (s) |
|---|---|---|---|---|
| 40-term `aux` sums of a 64-letter name, up to 16 MiB | 526,946 | 15.99 MiB | 276 | 0.29 |
| same, a 1000-letter name | 34,290 | 15.97 MiB | 97 | 0.09 |
| 20000 lines of 100 stray `$` (2,000,000 ODE0003 errors) | 2,000,010 | 1.93 MiB | 230 | 0.39 |
| one line of 2,000,000 stray `$` | 2,000,013 | 1.91 MiB | 248 | 0.41 |
| 12000 lines `aux mK=+*+*...` (malformed formulas) | 1,956,010 | 1.96 MiB | 673 | 0.76 |
| the 80-term file at 1,987,588 tokens plus `aux b[1..12100]=x+...` with 80 terms, the largest block `MAX_ARRAY_WORK` accepts (12200 gives ODE0071) | 1,987,755 | 1.99 MiB | 1186 | 1.22 |
| a 3-line main file with three `#include`s of 1,987,578-token files (ODE0072 at the first) | 3 × 1,987,578 on disk | 3 × 1.99 MiB | 537 | 0.39 |
| the 80-term file at 1,987,588 tokens plus one such `#include` (ODE0072) | 1,987,589 + 1,987,578 | 2 × 1.99 MiB | 1322 | 1.42 |

Lowering, on shapes the IR cannot share (single runs, `pc-cli parse` against `pc-cli ir`):

| Shape | Tokens | Text | Parse peak (MiB), time (s) | `ir` peak (MiB), time (s) |
|---|---|---|---|---|
| 40-term `aux` sums `x*c` with a different integer `c` in every term | 999,874 | 2.07 MiB | 388, 0.41 | 434, 0.52 (734,467 Aux nodes) |
| same | 1,999,900 | 4.25 MiB | 771, 0.82 | 863, 1.02, refused: `ir:too-large` (`MAX_NODES`, 1,000,000 DAG nodes) |

What the tables show:
- **Memory grows linearly in tokens.** The worst cost per token is about 420 bytes, base included (the `aux` sums, with names or numbers). The slope between 0.5M and 4M tokens is about 417 bytes per token.
- **Long names do not raise the cost under the 16 MiB text cap.** 8-letter names cost the same per token as `x`, and longer names fill the text with fewer tokens.
- **Errors do not raise the cost.** Two million stray characters or malformed formulas stay under the cost of the same number of good tokens.
- **A flat sum is refused today.** A left-to-right sum of more than 200 terms stops with ODE0017 (`MAX_DEPTH`, 200 levels). A balanced sum with parentheses is not refused, so it is in the table.
- **An array block adds up to about 0.39 GB.** `MAX_ARRAY_WORK` (2,000,000) bounds it independently of the token count: 1186 MiB against 795 MiB without it.
- **Includes add at most one more file.** ODE0072 stops resolving at the first include that passes 1 MiB, but that file has already been parsed in full. So a large main file plus one large include costs about both (1322 MiB), while three large includes cost no more than one.
- **Lowering adds little, and `MAX_NODES` bounds it.**
  - On the shapes that repeat one term, `pc-cli ir` adds about 0.3 s and no memory (single runs), because the IR shares equal subexpressions.
  - With a different constant in every term, `ir` adds 46 MiB at 1M tokens.
  - At 2M tokens lowering refuses the model with `ir:too-large` (`MAX_NODES`, 1,000,000 DAG nodes) at 92 MiB above the parse.
  - JIT compile time and memory are not measured; MATLAB step 3 measures them on this shape.
- **Lexing alone is cheap.** It takes 142 MiB and 0.08 s at 2M tokens, which is the token vector.

Benign sizes, for the headroom:

| Corpus | Largest | Tokens |
|---|---|---|
| 572 tracked `.ode` files | `crates/pc-ode/tests/invalid/ode0073.ode` (10,100 stray characters) | 10,101 |
| same, outside `tests/invalid/` | `crates/pc-engine/tests/models/hopf101.ode` | 558 |
| 95 generated models of the false-positive study (2026-12-03) | `combo-1001states-65tables.ode` | 152,984 |

STATUS rounded the last figure to 154000; the measured count is 152,984.

Not measured: the MATLAB process. `phasecont.Model` also lowers and JIT-compiles the model, and STATUS found that the engine parse was the peak of `scanModel`. The MATLAB numbers are part of the acceptance tests below, run with MATLAB alone.

## Part 1: token budget

- **Limit.** `pub const MAX_TOKENS: usize = 2_000_000` in `crates/pc-ode/src/lexer.rs`, next to `MAX_LINES`, exported from `lib.rs`. It is a working value, not owner-confirmed.
- **What counts.** Every token the lexer emits except Newline and Eof:
  - names, numbers and punctuation each count 1;
  - a `#` comment line counts 1;
  - each stray character counts 1, since it gives an Unknown token.
  - The count lives in `Lexer::push`, next to the line count.
- **Over the limit.** At the first token past the budget, the lexer reports error ODE0080 (`TOO_MANY_TOKENS`) on that token and stops: nothing after it is read, and Eof sits at the stop. This is the same mechanism as ODE0079.
  - Only one cap error is given: if the line cap and the budget are both reached, the first one reached reports.
  - A stray character at the stop also gets its own ODE0003, as it does at the line cap today.
- **Error text.** "the file has more than 2000000 tokens (names, numbers, operators and comments); nothing from here on is read, and the model is refused".
- **The cap error survives the diagnostic cap.** Today a file over the line cap whose earlier lines give more than 10000 diagnostics (100005 lines of `x'=-x` or of `par a=1`) loses its ODE0079 to the cap of `MAX_DIAGNOSTICS`. The model is still refused through ODE0073, but the reason is not shown. Through MATLAB the reason is lost sooner, in three places:
  - `pc-ffi` passes at most 1000 diagnostics across the ABI (`MAX_ABI_DIAGNOSTICS`, `crates/pc-ffi/src/parse.rs`), so the cap error is lost after 1000 earlier ones.
  - `phasecont.Model` raises the first error of the list (`build` in `toolbox/+phasecont/Model.m`), so any earlier error, such as one duplicate definition, is raised instead of the cap error.
  - `load` truncates at `MAX_DIAGNOSTICS` (10000), as above.
  The fix: keep ODE0079 and ODE0080 through both truncations, in place of the last kept diagnostic, and have `phasecont.Model` raise a cap error before the first error. This changes which diagnostics and which error message a refused file shows, so it is owner decision 6.
- **After `done`.** The lexer reads the whole file before the parser finds `done`, so tokens after `done` count. The parser drops what lies after `done`, the error included. So a model followed by a long tail of notes still loads, and its memory is still bounded, since the lexer stopped.
- **Includes, one budget per load (recommended).** The line cap is per file. If the budget were per file too, a main file at the budget plus one included file at the budget would cost both (1322 MiB above).
  - One counter shared by every file of a load caps the total instead. The include pass lexes an included file with the budget that is left.
  - The MATLAB front end refuses `#include` (ODE0060), so through MATLAB only the main file counts either way, and the choice affects `pc-cli` and `pc-lsp` only.
  - Catch: the main file is lexed whole before the include pass, so a long tail after `done` would spend the shared counter and leave an included file nothing. The shared counter therefore counts the main file's tokens only up to its `done`, which the parser knows. The tail is still capped by the main file's own budget, since the lexer stops at it either way.
- **Text size.**
  - Through MATLAB the text is capped at 16 MiB (`MAX_MODEL_TEXT`), and under that cap long names cost less per byte than short ones.
  - `pc-cli` and `pc-lsp` read files with `FsLoader`, which has no size cap, so 2M tokens of 1000-letter names would be 2 GB of text. The 2026-12-03 safety spec left the CLI read cap out of scope.
  - Applying the same 16 MiB cap in `FsLoader` would make the budget a bound there too. That is owner decision 3.
- **Cost of a refusal.** The parser still builds the statements before the stop, which is what it does today. The `done` rule only needs the statement walk, not the trees. So a refused file costs at most what a file at the budget costs: on the measured shapes, under 0.85 GB and 0.8 s, or up to about 1.2 GB with the largest array block. Today 16 MiB of `aux` sums takes 6.4 GB.
  - A later step could make a refusal cheaper: after a stop, the parser would walk the statements for `done` and build nothing. That step is not part of this plan.
- **Reach.** Every reader goes through `pc_ode::load`:
  - `pc-ffi` (`phasecont.Model`, `scanModel`, session loads);
  - `pc-cli`;
  - `pc-lsp`, so an editor shows ODE0080 on a huge file.

### Choosing the value

The earlier safety spec set each cap below about 1 s and a few hundred MB, and at least 10 times above the corpus maximum ("Cap values" in `2026-12-03-ode-safety-scan-design.md`). The worst peak below is 420 bytes per token at the budget, and the array column adds the measured 0.39 GB of the largest accepted array block.

| Budget | Worst peak, `pc-cli parse` | With the largest array block | Worst time | Over the largest tracked file | Over the largest generated model |
|---|---|---|---|---|---|
| 500,000 | about 0.21 GB | about 0.6 GB | about 0.2 s | 50 times | 3.3 times |
| 1,000,000 | about 0.42 GB | about 0.8 GB | about 0.4 s | 99 times | 6.5 times |
| 2,000,000 (working value) | about 0.84 GB | about 1.25 GB | about 0.8 s (1.2 s with the array block) | 198 times | 13 times |
| 4,000,000 | about 1.7 GB | about 2.1 GB | about 1.5 s | 396 times | 26 times |

How each value fares against that rule:
- **2,000,000** meets the 10-times rule on both corpora and the 1 s aim without arrays. Its peak exceeds "a few hundred MB": 0.84 GB, or 1.25 GB with an array block. After Part 2 it is about 0.56 GB without arrays, measured on the 80-term shape, and about 0.83 GB with an array block, an estimate.
- **1,000,000** meets every aim on the tracked corpus except the array case. It is only 6.5 times the largest generated model.
- `MAX_ARRAY_WORK` is not changed by this plan. Lowering it would shrink the array column for every budget; that would be a separate decision.

The owner picks the value.

## Part 2: no template copy in production loads

Who reads the template:
- `Loaded.template` is read only by `pc-ode`'s own tests: `src/expand/tests.rs`, `tests/limits.rs`, `tests/corpus.rs` and `tests/round_trip.rs`.
- The production callers of `load` never read it:
  - `pc-ffi` `parse.rs`;
  - `pc-cli` `main.rs` (`load_file`) and `ensemble.rs`;
  - `pc-lsp` `analysis.rs`.
- The `Loaded` type is passed through several `pc-cli` modules (`ircmd.rs`, `ddeeq.rs`, `text.rs`) and is a field of `pc-lsp`'s `Analysis`. The switch therefore changes those types, not only the calls.

The change:
- Add `pc_ode::load_expanded`, which returns the expanded list, the model info and the diagnostics, with no template.
- It moves the main file's statements one at a time into the include and expand pass, so each template statement is freed after it is expanded.
- Included files keep the borrowed path, since the include pass parses an included file once and can expand it more than once.
- `load` stays as it is for the tests.
- The production callers switch to `load_expanded`.
- Results do not change, and the snapshot of `pc-cli parse --json` and `pc-cli ir` over the tracked models must stay identical.

Expected saving, measured with a scratch probe of the two phases (single runs). "Template alone" is the parse phase: the tokens plus the template. "Full load" is the current peak.

| Shape (about 2M tokens) | Template alone (MiB) | Full load (MiB) | Saving |
|---|---|---|---|
| `aux` 80-term sums | 533 | 793 | 33% |
| same, 8-letter names | 539 | 799 | 33% |
| `par` lists | 279 | 541 | 48% |
| `@` lists | 293 | 297 | 1% |
| `aux` 40 `sin` terms | 387 | 508 | 24% |
| balanced sum, 2^19 `x` | 341 | 421 | 19% |
| `aux` 80-term sums plus the largest array block | 533 | 1184 | about 33%, estimated |

The last row is an estimate. With an array block the expanded list is the larger of the two, so the probe cannot isolate the saving. The template is about 391 MiB (533 minus the 142 MiB of tokens), so the peak without it would be about 793 MiB.

The saving is between 0 and about a half, not "about half" as STATUS estimated. Once the template is gone, the peak moves to the parse phase, where the token vector and the template are both alive. A lexer that streams tokens to the parser would remove that too, but it is a larger change and not part of this plan.

## Order and tests

Tests come first in each step, and every commit passes `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` and `cargo deny check`.

**1. Token budget tests (`crates/pc-ode/tests/limits.rs`):**
- exactly `MAX_TOKENS` tokens load with no ODE0080;
- one more token gives one ODE0080, on the first token past the budget, and the lexer stops there;
- a stray character as that token gives ODE0003 and ODE0080, and no other error;
- blank lines are not counted, and a `#` comment line counts 1;
- tokens after an early `done` do not refuse the model;
- a file over both caps gives one cap error;
- a file over a cap whose earlier lines give more than `MAX_DIAGNOSTICS` diagnostics still shows the cap error, and so does the ABI list past `MAX_ABI_DIAGNOSTICS`;
- with one budget per load: a main file and an included file share the budget, and the error falls in the file where the total passes it;
- with one budget per load: a long tail after the main file's `done` does not take budget from its includes;
- a proptest: a text over the budget with no early `done` always carries an error (ODE0079 or ODE0080);
- a corpus test: 10 times the largest token count of the tracked `.ode` files is at most `MAX_TOKENS`.

**2. Token budget code and docs:**
- `invalid.rs` gets a generated case for code 80, since the input is about 2 MB and is not committed as a file;
- the lexer change, and the include pass passing the budget that is left;
- a SPEC row in the limits table (next to "Lines");
- `language.md` ("Lines" and the diagnostics table);
- a CHANGELOG line that says the value is not owner-confirmed.

**3. MATLAB:**
- `ScanModelTest` gets a refused case over the budget and an accepted case just under it;
- with decision 6: a `phasecont.Model` test where an earlier error comes before the cap, which raises the cap error;
- run the full MATLAB suite;
- measure, with MATLAB alone, the process peak rise and time of `phasecont.Model` and `scanModel` on the 2M-token shapes, on the array-block shape, on the distinct-constant shape at 1M tokens (lowering and JIT of about 734,000 nodes) and on a refused 16 MiB file, and record the numbers in STATUS.

**4. Template drop:**
- test that `load_expanded` and `load` give the same expanded list and diagnostics on the tracked models and a proptest corpus;
- then the code, the type changes in `pc-cli` and `pc-lsp`, and the snapshot;
- re-run the Part 2 table with `pc-cli parse`, the array row included.

## Owner decisions

1. **The budget value.** The working value is 2,000,000, and "Choosing the value" gives the alternatives.
2. **One budget per load or per file.** Per load is recommended, since it bounds `pc-cli` and `pc-lsp` with includes, with the main file counted only up to its `done` (Includes bullet). MATLAB is the same either way.
3. **A 16 MiB read cap in `FsLoader`** for `pc-cli` and `pc-lsp`. Without it, the budget does not bound memory there when names are long.
4. **Approval of Part 2**, which changes no result.
5. **A cheaper refusal.** Whether a later step builds nothing after a stop. It is not part of this plan.
6. **Keep the cap error through the diagnostic caps** (ODE0079 today, ODE0080 with the budget): through `load`'s 10000, through the ABI's 1000, and as the error `phasecont.Model` raises, so a refused file always says why.
