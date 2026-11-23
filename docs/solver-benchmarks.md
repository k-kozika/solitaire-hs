# Solver strategy benchmarks

The later [Spider-specific experiment](../benchmarks/2026-11-23-spider/README.md)
solves 14 of the same 30 four-suit deals with a separate beam policy and work
budget. The five-policy results below remain the original controlled experiment.
That prototype has since been replaced by the [rule-driven beam search](solver-beam.md),
which derives its behavior from any definition. Historical implementations are
preserved with the original experiments under `source/`.

The experimental API in `Solitaire.Solver.Strategies` compares cold searches using
the existing engine's rules, legal transitions, victory check, and rule-aware
symmetry keys. Gameplay and the existing `solve` API keep their current behavior.

| CLI name | Search policy | Solution quality / memory |
|---|---|---|
| `current` | Existing lexicographic best-first, shared transition cache, loop removal and up to 512 shortening expansions | Baseline; no optimality guarantee |
| `bfs` | Unit-cost breadth-first, FIFO ties | A returned solution has minimum action count under the engine rules; can consume substantial memory |
| `greedy` | Goal progress, hidden cards, vacancies, then depth | Same main-search priority as current, without transition cache or shortening |
| `weighted-astar` | `g + 3h`, reopening shorter arrivals | Heuristic described below; no admissibility or approximation guarantee |
| `bounded-best-first` | `h`, retain at most 256 frontier nodes and 4,096 visited keys | Drop worst frontier nodes; evict visited keys FIFO; can revisit states and miss solutions |

For weighted A* and bounded best-first, `h` is:

```
6 × remaining goal cards + 4 × hidden cards - vacancies
  + 3 × exposed same-suit run breaks                         (CollectRun games)
  + 2 × blockers above the next foundation cards + 3 × cells (other games)
```

Each branch uses only its applicable line. A blocker count sums the card's depth
within its column. A run break separates adjacent exposed cards that do not
descend in the same suit. These heuristics use the complete board, including
hidden identities, just as the existing solver does. Weighted A* uses weight 3;
this heuristic is deliberately inadmissible, so no suboptimality bound is claimed.

One action means one `Draw` (including recycling) or one `Move`, including a
multi-card move. Automatic reveals and collections do not add actions. Only BFS
claims shortest paths. A budget limit or a pruned search never proves a deal
unwinnable. The bounded policy reports `Pruned` rather than `Exhaustive` if its
frontier empties after any eviction. State-count limits are not byte limits;
paths and transient allocations still require memory.

## Reproduce

Build normal and profiling executables in separate directories:

```sh
cabal build -O2 solitaire-bench
cabal build -O2 --enable-profiling --profiling-detail=all-functions \
  --builddir=build/benchmark-profile solitaire-bench
cabal list-bin -O2 solitaire-bench
cabal list-bin -O2 --enable-profiling --builddir=build/benchmark-profile solitaire-bench
```

Pass the resulting **absolute executable paths** to these commands:

```sh
python3 scripts/benchmark-strategies.py run \
  --binary /absolute/path/to/normal/solitaire-bench \
  --output benchmarks/new-run --count 30 --seed 20261123 --budget 10000
python3 scripts/benchmark-strategies.py profile \
  --binary /absolute/path/to/profiled/solitaire-bench \
  --output benchmarks/new-run
python3 scripts/benchmark-strategies.py summarize --output benchmarks/new-run
```

The runner requires Python 3.10+ and Linux (`sched_setaffinity`, `wait4`, Linux
`ru_maxrss` units). It uses only the Python standard library. The optional chart
script requires Matplotlib. Existing trial directories are never overwritten.
The profiler requires GHC profiling libraries for `base` and `containers`.

To examine a single deal:

```sh
cabal run -O2 solitaire-bench -- freecell weighted-astar 42 10000 256 4096 +RTS -T -s -A4m -M512m -K64m
```

The executable emits one JSON record, including the winning action sequence.
Every solution is replayed through `applyAction` and checked with `won`.
Invalid paths fail the process and stop the batch.

## Measurement contract

- Generate 30 unique unsigned 64-bit seeds using Python's `Random(20261123)`.
  Reuse the same seeds for all three games and all five policies. Seed values are
  in `seeds.json`; the game's own shuffle remains unchanged.
- Use the registered presets: draw-one Klondike with recycling, **four-suit,
  104-card Spider**, and standard 52-card FreeCell with multi-card moves allowed
  by vacancy capacity. These are not Microsoft FreeCell deal numbers.
- Run 450 independent processes, one at a time, pinned to the same CPU, in a
  reproducibly shuffled order. No search cache is shared across trials.
- Allow 10,000 expansions per trial, including current's solution-shortening
  work; enforce a 15-second process timeout and a 512 MiB GHC heap limit.
  The nursery is 4 MiB and maximum stack 64 MiB for every policy.
- `search_seconds` measures monotonic elapsed time after forcing the initial
  deal until the entire report/action list is forced. It excludes final replay
  validation and the final explicit GC. It includes normal GC and statistics
  bookkeeping during the search. The current baseline samples its internal state
  after each one-expansion slice; the others collect counters in their loops.
- `process_seconds` measures process start to exit, including generation, replay,
  RTS startup, reporting and shutdown. The parent blocks in `wait4`; it does not
  inflate short trials with timeout polling. `cpu_seconds` is child user+system
  CPU usage. Total time includes unsuccessful trials and enforced timeouts.
- `peak_rss_kib` is OS peak resident memory for that single child, from a fresh
  resource-accounting worker. It is not a cumulative maximum over earlier trials.
  RSS includes runtime overhead beyond the GHC heap limit.
- `allocated_bytes`, `max_live_bytes`, and `gc_seconds` come from GHC RTS stats.
  Allocations and GC include replay validation and the final forced collection;
  maximum live bytes is a GC-sampled residency maximum, not RSS or a continuous
  heap peak. Each trial's complete `+RTS -s` log is retained.
- A killed process can provide OS time/RSS/CPU statistics without a completed
  JSON/RTS report. Missing search/GC/allocation measurements remain missing;
  aggregate totals for those metrics are `null` when any trial is incomplete.
  `complete_statistics_trials` records coverage. Total process time always
  includes every trial.
- Frontier and visited counters are high-water marks after completed expansions.
  The current adapter can miss the final main-search expansion's peak when that
  same call immediately enters shortening and releases its frontier. Use RSS for
  the primary memory comparison. Cached edges are included in current's generated
  transition count; cache hits do not count again.
- Run each seed once. These are local observations, not statistically established
  speed claims. Timing includes host scheduling effects and should be repeated on
  the intended deployment machine before choosing a production policy.

## Results and profiles

[2026-11-23 report](../benchmarks/2026-11-23/README.md) contains the actual results
and interpretation. `results.jsonl` contains every trial and all winning actions;
`results.csv` omits the action text for spreadsheet use. `summary.json` / `.csv`
aggregate all 30 trials; `paired.json` compares action counts and search time
**only on the same seeds solved by both policies**. An empty intersection is
reported as zero paired solutions, not a tie in quality.

Detailed GHC cost-centre and heap profiles are captured separately for all 15
game/policy combinations: choose the median-process-time solved trial, or the
median trial when none were solved. These diagnostic reruns do not enter normal
timing rankings. `profiles.json` records the selection and verifies that status,
actions, expansions, and the exact action sequence match the unprofiled run.
Each profile directory contains `solitaire-bench.prof` (time/allocation by
function), `solitaire-bench.hp` (live heap by closure type with a requested
20 ms sampling interval), the
RTS summary, and the replayed result.

Generate standalone PNG/SVG figures with:

```sh
uv run --with matplotlib python scripts/plot-strategy-benchmarks.py benchmarks/new-run
```
