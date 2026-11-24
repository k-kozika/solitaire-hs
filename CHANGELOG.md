# Revision history for solitaire-hs

## 0.1.0.0 -- Unreleased

* Connect the Wasm API and browser worker to the current quality-diverse beam
  kernel, with exact resumable slices, bounded Undo roots and verified suffix reuse.
  Report pruned or budget-limited searches as undetermined.

* Share compiled automatic-rule plans between beam branching and closure, using
  the same automatic-rule implementation as ordinary gameplay.
* Make quality diversity with cached node features the default beam policy;
  retain explicit Ranked and pre-closure Diverse policies and CLI options.

* Add a shared solitaire engine and six game definitions.
* Add the terminal interface and bounded solver.
* Package the library, both executables, and rule checks with Cabal.
