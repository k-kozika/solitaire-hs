# Solver

Public API: [Solitaire.Solver](../src/Solitaire/Solver.hs); implementation: [private solver module](../internal/Solitaire/Solver/Internal.hs). The solver searches boards using the same `legalTransitions` and `won` functions as gameplay. It supports every registered definition without separate game-specific move logic.

For alternative search policies and the 30-seed Klondike/Spider/FreeCell
comparison, see [strategy benchmarks](solver-benchmarks.md).
The [rule-driven beam search](solver-beam.md) uses the same `Definition` interface
for every game, with a separate work budget that includes greedy closure scans.

## Command-line use

```sh
cabal run -O2 solitaire-solve -- GAME SEED BUDGET
```

All three arguments are required. Game IDs are case-insensitive. `SEED` is an unsigned 64-bit integer; `BUDGET` is a nonnegative integer no larger than the executable's `maxBound :: Int`.

```sh
cabal run -O2 solitaire-solve -- klondike 7 3500
```

Select the rule-driven beam policy for any definition with `--beam`:

```sh
cabal run -O2 solitaire-solve -- --beam spider 542614340635066467 500000
```

`--beam` uses quality diversity with shared automatic-rule plans and node
features. `--beam-quality` names that policy explicitly; `--beam-ranked`
selects score-only ranking, and `--beam-diverse` also offers pre-closure boards.

For this policy, the budget includes greedy closure scans as well as full
expansions. See [rule-driven beam search](solver-beam.md) for those limits and
result semantics. The default command and resumable best-first interface below
retain their existing expansion-budget semantics.

This seed and budget are also exercised by the native test suite. Optimization is useful for search performance but does not change the rules.

## Results

```haskell
data SearchResult
  = Solved [Action]
  | Exhausted
  | LimitReached
```

| Result | Meaning | Terminal output |
| --- | --- | --- |
| `Solved actions` | A path to a winning board was found | `Solved in N actions.`, then one Haskell action per line |
| `Exhausted` | The frontier is empty; no winning board is reachable under the supplied rules and state | `No solution in the reachable state space.` |
| `LimitReached` | Search has no winning candidate and needs another expansion beyond its budget | `Search limit reached.` |

`LimitReached` does not establish that a deal is unwinnable. The command reports search outcomes as text; they are not assigned distinct process exit codes. Invalid arguments or a failed initial deal terminate with an error.

Actions are printed with their derived Haskell representation, such as `Move 1 (Pile Tableau 1) (Pile Foundation 1)` and `Draw`. This output is not directly the interactive terminal's `move t1 f1` syntax.

## Budget semantics

The budget counts expanded boards across both the main search and solution shortening, not generated successors, visited boards, moves in the solution, or elapsed time. One expansion enumerates all legal transitions of a board, including when those transitions are reused from the shared cache. Skipping a stale frontier entry does not spend an expansion.

The search checks for a winning board before spending an expansion. An already won board returns `Solved []` with zero budget. A winning successor can also be recognized after the last permitted expansion. A non-winning initial board with zero budget returns `LimitReached`, even if it would prove to have no legal moves.

`solve budget` returns its best validated candidate if the budget ends during shortening. A resumable `advance budget` instead returns `Searching` until shortening finishes, so the Worker continues before displaying a solution. Both APIs spend at most the supplied budget; the difference is whether an unfinished shortening phase can be returned as a solution. Known solutions for the exact starting board return without further expansions.

At the library level a negative budget is clamped to zero. The command-line interface rejects negative budgets.

## Search order

The frontier is ordered by:

1. Higher `goalProgress`.
2. Fewer face-down cards outside stock piles.
3. More empty tableau columns and free cells.
4. Shallower path depth.
5. Insertion order as a final tie-breaker.

The private `SearchKey` sorts entire piles within interchangeable `Tableau`, `Cell`, and `Foundation` groups. Card order, faces, and hidden card identities all remain significant. Stock and waste are never normalized. An entire group is excluded from normalization when a transfer uses an `ExactPile` in that group, a stock rule names an individual pile in it, it receives `DealAcross` cards, or it is a source or destination of `CollectRun`. Klondike columns can therefore be exchanged; Spider columns and Clock foundations stay distinct. Boards and returned actions retain their actual pile numbers.

The visited map stores the smallest discovered depth and an actual representative for each key. A strictly shorter arrival replaces the representative and is enqueued again. Older, deeper frontier entries are discarded without expansion. Equal-depth arrivals retain insertion order. This removes redundant whole-column King moves while preserving moves that reveal hidden cards, and still terminates on finite cycles such as repeated stock recycling.

This is a heuristic best-first search followed by bounded shortening; it does not guarantee a shortest solution. The evaluation function and tie-breaking order are unchanged. The one-shot expansion budget is not a memory limit: the frontier and visited map can grow substantially. Sessions also have configurable retention limits.

## Solution shortening

After finding a solution, including a connection to a cached suffix, the solver releases the main frontier and visited map. It first replays the path and removes intervals that return to the same search key. If pile arrangements differ, it maps the later piles onto the earlier arrangement and rewrites subsequent move sources and destinations. Stock order and positions remain exact.

Next it runs deterministic breadth-first searches from successive positions in the candidate, looking for shorter connections to later positions. Shortening uses at most **512 expansions** in total, **16 per starting position**, and **depth 4**. Starts are processed from the beginning; successors keep engine order. An accepted replacement resumes shortening at the replacement position. The queue, visited keys, position index, and consumed allowance are retained across slices.

Only strictly shorter replacements are accepted. Each replacement and the completed solution are replayed through `applyAction` and checked with `won`; invalid replacements are discarded. A retention stop during shortening returns the valid incumbent as `Solved`.

The board includes face-down card identities. The solver therefore searches with knowledge of the complete deal, rather than modeling decisions made without knowing hidden cards.

## Library use and replay

```haskell
solve :: Int -> Definition -> Board -> SearchResult
```

Search can begin from an initial deal or a partially played board. Supply the same definition used to create and update that board.

```haskell
import Control.Monad (foldM)
import Solitaire.Engine
import Solitaire.Games (klondike)
import Solitaire.Solver

solveAndReplay :: Either String Bool
solveAndReplay = do
  board <- newGame klondike 7
  case solve 3500 klondike board of
    Solved actions -> do
      final <- foldM (applyAction klondike) board actions
      pure (won klondike final)
    Exhausted -> Left "No reachable winning board."
    LimitReached -> Left "Search budget exhausted."
```

The returned list is in execution order and contains explicit player actions only. Automatic reveals and collections happen when each action is replayed through the engine.

The APIs on this page describe the native best-first solver. The [Wasm facade](wasm-api.md#solver-results) and browser worker use the current [beam search](solver-beam.md) instead, with different work accounting and inconclusive stopping semantics.

## Resumable sessions

```haskell
newSolver :: SolverLimits -> Definition -> Board -> Solver
selectBoard :: Board -> Solver -> Solver
advance :: Int -> Solver -> (SearchProgress, Solver)

defaultSolverLimits = SolverLimits { maxSearches = 8, maxEntries = 100000 }
```

`Solver` is opaque and permanently bound to its `Definition`. Keep the returned
solver after every call. `selectBoard` chooses a starting board without expanding
it. Returning to a retained board resumes its frontier, visited map, paths,
insertion tickets, and shortening phase. Each starting board has its own visited map. All searches in
a session share generated transitions, scores and proven results by exact board.
Finalized winning paths register their remaining actions on every actual intermediate
board. A cached solution is replaced only by a strictly shorter one; equal-length
solutions keep the existing path. Returning to a completed search also picks up a
shorter shared proof if one has since been saved. Negative results are registered
only after exhaustive proof, for the exact root and retained actual representatives,
never from a cycle or a limit.

`Searching n` means more work remains; `Finished result n` contains only `Solved`
or `Exhausted`; `RetentionLimit n` means the position is still undetermined.
`n` is the selected search's cumulative expansion count. Additional budgets are
clamped at zero and can be split without changing search order or budget use.
Known exact-root solutions and proven exhausted boards can resolve without expansions.
A cached suffix encountered below the root enters shortening. During shortening,
`Searching n` includes both kinds of expansions. `solve` uses these same steps with
unrestricted retention and returns its incumbent if shortening outlasts the budget.

Retention entries count each search's visited keys and frontier entries, plus
shared cache keys and stored transitions. During shortening they also count target
index keys, BFS visited keys, and queued BFS nodes. Paths and card counts are not
separate entries. When space is needed, whole inactive searches are removed oldest first,
then shared cache keys in insertion order. The active visited set and frontier
are never partially removed. A main-search expansion that cannot fit is rolled
back as a whole and reports `RetentionLimit`; retrying does not lose its pending
board or claim exhaustion. During shortening an oversized expansion is also
rolled back, and the valid incumbent is returned as `Solved`. At least the selected search is retained even when configured
limits are smaller than its initial state. Selecting an evicted root starts a
fresh search, which can still use retained shared proof or transitions.

Use `solverStats` to inspect retained search/entry counts, committed transition
generations, and `shorteningExpansions` for the selected search. The progress count
minus `shorteningExpansions` is the main-search expansion count. To compare cold searches and reuse locally, run:

```sh
cabal exec -- runghc -isrc -iinternal scripts/benchmark-solver.hs
```

Sessions live only in memory. Create a new solver for a new deal.

The benchmark prints solution action counts, total expansions, and shortening
expansions along with timing, retention, and reuse statistics. Timings are local
measurements rather than performance thresholds. Native regressions include a
fixed two-suit endgame reduced from 25 actions (13 draws) to 22 actions (9 draws),
with both paths replayed to victory. Klondike seed 7 and a partially played position
are also replayed to victory.
