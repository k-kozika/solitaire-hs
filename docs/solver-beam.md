# Rule-driven search

The engine and solvers consume `Definition` values. Search does not import the
game catalog or inspect `gameName`. The same search can be used for registered
games, renamed definitions, or new combinations of rules.

```haskell
import Solitaire.Engine
import Solitaire.Solver

result = searchBeam defaultBeamLimits definition board
```

`Solitaire.Solver.Beam` also exposes this interface directly. The previous
`Solitaire.Solver.Spider` and its dedicated executable have been replaced.

The Wasm facade and browser worker use this same default policy and kernel.
Native callers can also advance an immutable suspended beam search:

```haskell
search = newBeamSearch defaultBeamLimits definition board
(progress, next) = advanceBeamSearch 32 search
```

Keep `next` for the next slice. `BeamSearching n` reports cumulative work;
`BeamFinished result` contains the ordinary `BeamResult`. Each call spends at
most its additional work allowance, including closure scans. Partial closures
and layers remain suspended, so any slicing preserves the cold search's complete
result and counters. The original search remains unchanged. Negative allowances
behave as zero. A zero-work call can observe a result without additional search.
The [Wasm session adapter](wasm-api.md#solver-references) adds bounded Undo roots
and replay-verified winning suffixes, and maps heuristic stops to `LimitReached`.

## Compiling rule data

The private `Solitaire.Solver.Rules` module compiles one search plan from the
definition and the actual starting pile set:

| Definition data | Derived search behavior |
|---|---|
| `transfers` and their selectors | Working piles, move sequences, build sequences, temporary empty-only destinations |
| `CollectRun source target sequence count expose` | Candidate joins using that sequence in that source group; collection features |
| `DealAcross source group filled` | Stock phase from the actual number of destination piles |
| Non-recycling `DrawTo source target count False` | Stock phase from the data-defined draw count |
| `goal` | Progress and potential goal-building blockers |
| Exact selectors, stock rules and automatic rules | Which groups can be normalized without erasing positional constraints |

Sequences are interpreted by the engine's shared `sequencePrefix`, `follows`,
and `fitsPlacement` functions. Search contains no fixed suit relation, rank
direction, stock pile number, or column count. The weighted best-first policies
also use these compiled features rather than a special case for a preset.

Beam search and the cold-search alternatives compile the engine's transfer
routes once per search, reusing them for every expanded board. Source and
destination matching is static; visibility, run lengths, vacancy capacity and
placement remain checks against the current board. Move order, automatic
effects and the logical work budget are unchanged.

The transition plan also compiles the pile lists used by automatic rules.
`plannedTransitions` and `plannedAction` reuse those lists; ordinary `applyAction`
builds them for its resulting board. All three execute the same automatic-rule
implementation, preserving rule order, pile order, repeated collection, exposure
and the first available collection sink. Greedy joins use `plannedAction` with
the same transition plan as branching. Plans require a fixed definition and pile
set, including when that set has sparse IDs or only part of the usual layout.

Greedy closure is a search heuristic inferred from collection rules. For every
declared collection sequence, it finds maximal exposed prefixes that can join a
compatible pile in that source group. It prefers joins uncovering hidden cards,
then longer runs, and checks every action with `applyAction`. Arbitrary definitions
can make such commitments unhelpful; work limits bound closure as well as branching.
Closure never constitutes a new game rule or an exhaustion proof.

## State identity

Keys encode all faces and card identities in byte strings using the starting
pile order. Only rule-proven symmetries are normalized.

Contiguous pile groups are prepared once. Keys encode those groups directly,
sorting only interchangeable groups, without constructing a temporary Map.
This preserves the previous key bytes, including separators and stock phases,
and therefore preserves the deterministic hash used for score ties.

A stock pile can be represented by its remaining phase only when the stock rule
consumes a fixed suffix, does not recycle, and no transfer or automatic rule can
otherwise change that pile. Other stock and waste contents stay exact.

An automatic collection sink is omitted only when there is exactly one eligible
sink group, all existing nonempty piles have the declared uniform collection
size, no other rule accesses it, and its capacity can hold **all cards in the
starting board**. This prevents destination exhaustion from making source order
significant. Multiple sink groups and undersized sinks are retained conservatively.

After a permanently consuming stock becomes empty, the plan can remove that
stock rule's positional constraint. Exact source/destination selectors and all
other order-sensitive rules still prevent normalization. A pile that can later
receive stock again never enables that relaxation.

## Beam search

Each layer enumerates legal transitions and closes successors using the compiled
collection patterns. Candidates are bucketed by remaining finite-stock phase,
and at most `beamWidth` candidates survive per phase. This policy is applied to
every definition; definitions without finite stock have a single phase.

The common score uses only data-defined sequences on working piles:

```text
1000 × goal progress - 80 × hidden cards + 250 × vacancies
  + 80 × movement/collection adjacencies + 3 × building adjacencies
```

Equal scores use a deterministic
64-bit hash with seed 2, then the full key to break hash collisions. The visited
map contains retained beam states and their best actual action counts. Pending
duplicates retain the shortest arrival; a strictly shorter visited arrival can
reopen a state. Actual action counts include greedy joins, and are updated
incrementally. Scoring is delayed until after duplicate rejection.

All policies retain two alternative rank slices every fourth
layer, bounded by 32 checkpoints, 4,096 reserved nodes, 32 recoveries and two
deviations on a recovered path. If the frontier empties or reaches the depth
limit, search restores a checkpoint's prefix visited map before continuing.
All attempts share the same work allowance. This is a bounded discrepancy
heuristic, without the completeness guarantees of exhaustive beam-stack search.

The default `QualityDiverseBeam` keeps greedy closure. It retains the best half
of each phase's width by score, then favors feature profiles not represented in
that half before filling by score. Goal progress, hidden cards, vacancies and
the two rule-derived adjacency counts are computed once per accepted node and
shared by scoring and diversity selection. Profiles never substitute for exact
state identity. Total width and recovery bounds stay the same.

`searchBeamWith RankedBeam` retains the original score-only ordering.
`searchBeamWith DiverseBeam` retains the existing diversity policy that also
offers each successor's board before greedy closure. Expanding such a board can
choose a different join or another legal action. These alternatives are useful
for some definitions but are not included in the default policy.

The default changed after the [six-proposal experiment](../benchmarks/2026-11-23-followup-study/README.md).
On 120 new game/deal pairs the combined policy solved 85 instead of 78, with
11 new wins and four regressions. Ranked remains available; no game name selects
a policy or changes its settings. The [application checks](../benchmarks/2026-11-23-followup-applied/README.md)
compare full paths and counters against the frozen experiment.

```haskell
defaultBeamLimits = BeamLimits
  { beamWorkLimit = 500000
  , beamWidth = 64
  , beamDepthLimit = 500
  }

searchBeam :: BeamLimits -> Definition -> Board -> BeamResult
```

One work unit is a full legal-transition enumeration or one closure scan,
including a scan that finds no join. `beamBranchExpansions + beamClosureScans`
never exceeds the work limit. Winning roots and successors require no extra
scan. Depth counts beam layers; returned actions include every closure move.
`beamPeakFrontier` counts retained beam nodes, excluding the transient candidate
pool. Beam pruning and closure can discard winning lines and shortest paths;
`BeamPruned` and `BeamWorkLimit` leave solvability undetermined.

## Commands and measurements

The ordinary solver retains its resumable best-first implementation. Select the
rule-driven beam policy explicitly, for **any** game:

```sh
cabal run -O2 solitaire-solve -- --beam spider 542614340635066467 500000
cabal run -O2 solitaire-solve -- --beam freecell 42 500000
cabal run -O2 solitaire-solve -- --beam-ranked freecell 42 500000
cabal run -O2 solitaire-solve -- --beam-diverse freecell 42 500000
cabal run -O2 solitaire-beam-bench -- spider beam 542614340635066467 500000 64 500 +RTS -T -s -A4m -M512m -K64m
cabal run -O2 solitaire-beam-bench -- spider beam-diverse 542614340635066467 500000 64 500 +RTS -T -s -A4m -M512m -K64m
```

`--beam-quality` is an explicit alias for `--beam`. The benchmark executable
likewise accepts `beam` / `beam-quality`, `beam-ranked`, and `beam-diverse`.
Historical benchmark snapshots used `beam` for Ranked; use `beam-ranked` when
comparing a current build against those recorded Ranked traces.

The benchmark accepts a game ID only to select its `Definition`. It replays
every winning path through the engine and emits JSON with the full action list.

```sh
cabal build -O2 solitaire-beam-bench
cabal list-bin -O2 solitaire-beam-bench
python3 scripts/benchmark-beam.py --game spider \
  --binary /absolute/path/to/solitaire-beam-bench --output benchmarks/new-beam-run
```

The runner supports the other registered definitions with `--game`. It uses the
original 30-seed file by default, one pinned process at a time, a 30-second timeout
and 512 MiB heap limit. Add `--profile-binary` after building the same executable
with `--enable-profiling --profiling-detail=all-functions` in a separate build
directory to capture a median-time solved trial's cost-centre and heap profiles.

The [rule-driven regression experiment](../benchmarks/2026-11-23-rule-beam/README.md)
compares the same 30 deals against the prior specialized implementation. The
[three-game timing experiment](../benchmarks/2026-11-23-common-games/README.md)
measures this same binary and configuration on the original 30 seeds for
Klondike, Spider, and FreeCell, including successful solve-time distributions.
The
[original five-policy experiment](../benchmarks/2026-11-23/README.md) and
[specialized prototype experiment](../benchmarks/2026-11-23-spider/README.md)
retain their raw measurements and exact source snapshots under `source/`.

The [improvement study](beam-improvements.md) records the original diagnoses and
proposals. The [four-stage experiment](../benchmarks/2026-11-23-four-stages/README.md)
implements them cumulatively on the original 90 game/deal pairs, with immutable
source snapshots, paired success regressions, action counts, timings and RTS
allocation/GC statistics. Each stage can be reproduced with
`scripts/benchmark-beam-stage.py`; `--algorithm beam-diverse` selects the fourth
stage. Comparison and plotting use `scripts/compare-beam-stages.py` and
`scripts/plot-beam-stages.py`.
