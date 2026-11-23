#!/usr/bin/env python3
"""Build independent, frozen variants for the next RankedBeam experiment."""

from __future__ import annotations

import argparse
import difflib
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"
VARIANTS = {
    "baseline": (),
    "routes": ("ROUTES",),
    "closure-priority": ("JOIN_PRIORITY",),
    "closure-cache": ("CLOSURE_CACHE",),
    "recovery-schedule": ("RECOVERY_SCHEDULE",),
    "recovery-cap": ("RECOVERY_CAP",),
    "score-space": ("SCORE_SPACE",),
    "diversity-only": ("DIVERSITY",),
    "closure-only": ("RAW",),
    "closure-reserve": ("RAW_RESERVE",),
    "diverse": ("DIVERSITY", "RAW"),
    "key-plan": ("KEY_PLAN",),
    "routes-key": ("ROUTES", "KEY_PLAN"),
    "routes-key-diversity": ("ROUTES", "KEY_PLAN", "DIVERSITY"),
}
DEFAULT_VARIANTS = [name for name in VARIANTS if not name.startswith("routes-key")]
if (STUDY / "selection.json").exists():
    VARIANTS["final-search"] = tuple(
        json.loads((STUDY / "selection.json").read_text())["combined_flags"]
    )


def replace_once(text: str, old: str, new: str) -> str:
    """Fail closed if the frozen baseline no longer has the expected anchor."""
    if text.count(old) != 1:
        raise ValueError(f"Expected one anchor, found {text.count(old)}: {old[:100]}")
    return text.replace(old, new, 1)


def engine_source(text: str) -> str:
    """Add a route compiler while retaining the original transition enumerator."""
    text = text.replace(
        ", newGame, applyAction, legalActions, legalTransitions, won,",
        ", TransitionPlan, compileTransitions, plannedTransitions\n  , newGame, applyAction, legalActions, legalTransitions, won,",
    )
    return (
        text
        + r"""

-- Experimental compiled routes. The board supplies the actual pile set.
data TransitionPlan = TransitionPlan Definition [(Pile, [(Pile, [(MoveLimit, Placement)])])]

compileTransitions :: Definition -> Board -> TransitionPlan
compileTransitions def root = TransitionPlan def
  [(source, [(target, matching)
    | target <- Map.keys root, source /= target
    , let matching = [(limit, placement) | Transfer from to limit placement <- transfers def,
                      matches from source, matches to target]
    , not (null matching)]) | source <- Map.keys root]

plannedTransitions :: TransitionPlan -> Board -> [(Action, Board)]
plannedTransitions (TransitionPlan def routes) board = draw ++ moves
  where
    vacancies = countVacancies board
    draw = [(Draw, next) | Right next <- [applyActionWithVacancies def vacancies board Draw]]
    moves =
      [(Move count source target, settle (automatic def)
          (push target selected (Map.insert source remaining board)))
      | (source, targets) <- routes
      , let entries = pileCards board source
            visible = [card | Entry Up card <- takeWhile exposed entries]
            visibleCount = length visible
            bound Single = 1
            bound AnyFaceUp = visibleCount
            bound (Run order) = runLength order visible
            bound (ByVacancies order _ _) = runLength order visible
            -- Each move limit is evaluated once per source, not per candidate.
            sourceBounds = [(target, [(limit, placement, bound limit)
              | (limit, placement) <- matching]) | (target, matching) <- targets]
      , visibleCount > 0
      , (target, matching) <- sourceBounds
      , let effective (ByVacancies _ cells columns, _, n) = fromInteger
              (min (toInteger n) (moveCapacity vacancies board source target cells columns))
            effective (_, _, n) = n
            permitted = [(effective route, placement) | route@(_, placement, _) <- matching]
            maxCount = maximum (0 : map fst permitted)
      , (count, bottom) <- zip [1 .. maxCount] visible
      , any (\(capacity, placement) -> count <= capacity &&
          fitsPlacement placement bottom (pileCards board target)) permitted
      , let (selected, remaining) = splitAt count entries]
    exposed (Entry face _) = face == Up
"""
    )


def rules_source(text: str) -> str:
    """Add independently selected closure and vacancy experiments."""
    text = "{-# LANGUAGE CPP #-}\n" + text
    text = text.replace(
        ", ruleJoins, ruleProfile, heuristicCost",
        ", ruleJoins, ruleProfile, heuristicCost, ruleExactKey, ruleHasClosure",
    )
    text = replace_once(
        text,
        "  , bufferPiles :: [Pile]",
        "  , bufferPiles :: [Pile]\n  , vacancyWeights :: [(Pile, Int)]\n  , capacityGroups :: [(Group, Group)]",
    )
    text = replace_once(
        text,
        "NoStock}) routes buffers",
        "NoStock}) routes buffers vacancyPairs capacityPairs",
    )
    anchor = "    emptyOnly EmptyOnly = True"
    text = replace_once(
        text,
        anchor,
        r"""
    cardTypes = List.nub [Card r s | s <- deckSuits def, r <- [minBound .. maxBound]]
    vacancyPairs = [(p, 250 * length [card | card <- cardTypes,
      any (\(Transfer _ to _ placement) -> selects to p && fitsPlacement placement card [])
        (transfers def)] `div` max 1 (length cardTypes)) | p <- working]
    capacityPairs = List.nub [(cells, columns)
      | Transfer _ _ (ByVacancies _ cells columns) _ <- transfers def]
"""
        + anchor,
    )
    start = text.index("ruleJoins ::")
    end = text.index("\nadjacencies ::", start)
    original = text[start:end]
    replacement = r"""
ruleJoins :: SearchRules -> Board -> [(Int, Action, Board)]
ruleJoins rules board = take 1
  [(priority, action, next)
  | (priority, action) <- List.sortOn (negate . fst) proposals
  , Right next <- [applyAction (ruleDefinition rules) board action]]
  where
    proposals =
      [(count + 100 * fromEnum (covered rest), Move count source target)
      | (sources, order) <- closurePatterns rules
      , source <- sources
      , let (chunk, rest) = sequencePrefix order (pileCards board source)
      , Entry _ bottom : _ <- [reverse chunk]
      , let count = length chunk
      , target <- sources, source /= target
      , Entry Up parent : _ <- [pileCards board target]
      , follows order parent bottom]
    covered (Entry Down _ : _) = True
    covered _ = False
"""
    text = (
        text[:start]
        + "#ifdef JOIN_PRIORITY\n"
        + replacement
        + "#else\n"
        + original
        + "\n#endif\n"
        + text[end:]
    )
    text = replace_once(
        text,
        "  1000 * progress - 80 * hidden + 250 * vacant +",
        """  1000 * progress - 80 * hidden +
#ifdef SCORE_SPACE
    vacancyValue rules board +
#else
    250 * vacant +
#endif""",
    )
    return (
        text
        + r"""

-- Exact, concrete pile order; never reuse action coordinates across symmetry.
ruleExactKey :: Board -> Bytes.ByteString
ruleExactKey board = Bytes.pack (concatMap ((0 :) . map encode) (Map.elems board))
  where
    encode (Entry face (Card r s)) = fromIntegral
      (1 + fromEnum r * 4 + fromEnum s + if face == Down then 52 else 0)

ruleHasClosure :: SearchRules -> Bool
ruleHasClosure = not . null . closurePatterns

vacancyValue :: SearchRules -> Board -> Int
vacancyValue rules board = sum [weight | (pile, weight) <- vacancyWeights rules,
  null (pileCards board pile)] + 80 * sum
  [integerLog (1 + vacant cells) + vacant columns | (cells, columns) <- capacityGroups rules]
  where
    vacant group = length [() | (Pile g _, entries) <- Map.toList board, g == group, null entries]
    integerLog :: Int -> Int
    integerLog n | n <= 1 = 0
                 | otherwise = 1 + integerLog (n `div` 2)
"""
    )


def beam_source(text: str) -> str:
    """Instrument the common engine; CPP selects one independent experiment."""
    text = "{-# LANGUAGE CPP #-}\n" + text
    text = replace_once(
        text,
        "  , beamClosureAlternatives :: !Int",
        """  , beamClosureAlternatives :: !Int
  , beamCacheHits :: !Int, beamAvoidedClosureScans :: !Int
  , beamScheduledRecoveries :: !Int, beamPeakCandidates :: !Int""",
    )
    text = replace_once(
        text,
        "  , cAlternatives :: !Int",
        """  , cAlternatives :: !Int
  , cCache :: !(Map.Map Bytes.ByteString (Board, [Action], Int, Int))
  , cCacheHits :: !Int, cAvoidedScans :: !Int
  , cScheduled :: !Int, cNextSwitch :: !Int, cCandidates :: !Int
  , cRaw :: !(Map.Map Bytes.ByteString Node)""",
    )
    text = replace_once(
        text, "policy == DiverseBeam, moves > 0,", "keepRaw policy, moves > 0,"
    )
    text = replace_once(
        text,
        "(length roots - 1)\n  in",
        """(length roots - 1)
        Map.empty 0 0 0 (budget `div` 2) 0 Map.empty
      initialFrames = [Recovery 0 1 Map.empty [[node rules initial [] 0]] 1 |
        reserveRaw, moves > 0, ruleKey rules initial /= key]
  in""",
    )
    text = replace_once(
        text,
        "(addKeys Map.empty roots) roots []",
        "(addKeys Map.empty roots) roots initialFrames",
    )
    text = replace_once(
        text,
        "    rules = compileRules def initial",
        """    rules = compileRules def initial
    transitionPlan = compileTransitions def initial""",
    )
    text = replace_once(
        text,
        "      (cAlternatives counts)\n",
        """      (cAlternatives counts)
      (cCacheHits counts) (cAvoidedScans counts) (cScheduled counts) (cCandidates counts)
""",
    )
    text = replace_once(
        text, "policy == RankedBeam = sorted", "not (useDiversity policy) = sorted"
    )
    text = replace_once(
        text, "cRecoveries counts >= 32", "cRecoveries counts >= recoveryLimit"
    )
    text = replace_once(
        text,
        "      | null ready || depth >= depthLimit = recover counts frames",
        """      | scheduled && spent counts >= cNextSwitch counts && cScheduled counts < 2 && not (null frames) =
          recover (counts {cScheduled = cScheduled counts + 1,
            cNextSwitch = spent counts + max 1 (budget `div` 4)}) frames
      | null ready || depth >= depthLimit = recover counts frames""",
    )
    text = replace_once(
        text,
        "      in layers (depth + 1) deviations updated seen' next saved",
        """          rawSorted = List.sortOn priority (Map.elems (cRaw counts))
          rawSlices = take (max 1 (width `div` 8)) rawSorted
          saved' = if null rawSlices then saved else boundRecovery
            (Recovery (depth + 1) (deviations + 1) seen [rawSlices] (length rawSlices) : saved)
          updated' = updated {cRaw = Map.empty,
            cCandidates = max (cCandidates counts) (Map.size candidates + Map.size (cRaw counts)),
            cReserve = max (cReserve updated) (sum (map reserveCost saved'))}
      in layers (depth + 1) deviations updated' seen' next saved'""",
    )
    text = replace_once(
        text,
        "          let edges = legalTransitions def board",
        """          let edges =
#ifdef ROUTES
                plannedTransitions transitionPlan board
#else
                legalTransitions def board
#endif""",
    )
    text = replace_once(
        text,
        "      let (board, actions, addedScans, addedMoves, closed) =\n            closeRuns rules (budget - spent counts) raw (action : path)",
        """      let (board, actions, addedScans, addedMoves, closed, cachedCounts) =
            cachedClose rules (budget - spent counts) raw (action : path) counts""",
    )
    text = replace_once(
        text,
        "updated = counts {cScans = cScans counts + addedScans,\n            cMoves = cMoves counts + addedMoves, cProgress = max (cProgress counts) collected}",
        """updated = cachedCounts {cScans = cScans counts + addedScans,
            cMoves = cMoves counts + addedMoves, cProgress = max (cProgress counts) collected}""",
    )
    text = replace_once(
        text,
        "if policy == DiverseBeam && addedMoves > 0",
        "if keepRaw policy && addedMoves > 0",
    )
    text = replace_once(
        text,
        "finalCounts = counted' {cAlternatives = cAlternatives counted' + fromEnum accepted}",
        """(rawPending, rawCounts, rawAccepted) =
                    if reserveRaw && addedMoves > 0 && deviations < 2
                    then offer counted' seen (cRaw counted') raw (action : path) (steps + 1)
                    else (cRaw counted', counted', False)
                  finalCounts = rawCounts {cRaw = rawPending,
                    cAlternatives = cAlternatives counted' + fromEnum accepted + fromEnum rawAccepted}""",
    )
    return (
        text
        + r"""

useDiversity :: BeamPolicy -> Bool
useDiversity policy = policy == DiverseBeam ||
#ifdef DIVERSITY
  True
#else
  False
#endif

keepRaw :: BeamPolicy -> Bool
keepRaw policy = policy == DiverseBeam ||
#ifdef RAW
  True
#else
  False
#endif

reserveRaw :: Bool
#ifdef RAW_RESERVE
reserveRaw = True
#else
reserveRaw = False
#endif

scheduled :: Bool
#ifdef RECOVERY_SCHEDULE
scheduled = True
#else
scheduled = False
#endif

recoveryLimit :: Int
#ifdef RECOVERY_CAP
recoveryLimit = 128
#else
recoveryLimit = 32
#endif

cachedClose :: SearchRules -> Int -> Board -> [Action] -> Counts
  -> (Board, [Action], Int, Int, Bool, Counts)
#ifdef CLOSURE_CACHE
cachedClose rules allowance raw path counts
  | not (ruleHasClosure rules) = plain
  | Just (board, suffix, scans, moves) <- Map.lookup key (cCache counts), scans <= allowance =
      (board, suffix ++ path, scans, moves, True,
        counts {cCacheHits = cCacheHits counts + 1, cAvoidedScans = cAvoidedScans counts + scans})
  | otherwise =
      let (board, suffix, scans, moves, closed) = closeRuns rules allowance raw []
          prior = if Map.size (cCache counts) >= 4096 then Map.empty else cCache counts
          next = if closed then Map.insert key (board, suffix, scans, moves) prior else cCache counts
      in (board, suffix ++ path, scans, moves, closed, counts {cCache = next})
  where
    key = ruleExactKey raw
    plain = let (b, p, s, m, c) = closeRuns rules allowance raw path in (b, p, s, m, c, counts)
#else
cachedClose rules allowance raw path counts =
  let (board, actions, scans, moves, closed) = closeRuns rules allowance raw path
  in (board, actions, scans, moves, closed, counts)
#endif
"""
    )


def key_source(text: str) -> str:
    """Encode precompiled pile groups directly, preserving exact key bytes."""
    text = replace_once(
        text,
        "  , capacityGroups :: [(Group, Group)]",
        "  , capacityGroups :: [(Group, Group)]\n  , keyGroups :: [[Pile]]",
    )
    text = replace_once(
        text,
        "routes buffers vacancyPairs capacityPairs",
        "routes buffers vacancyPairs capacityPairs (List.groupBy sameGroup keys)",
    )
    text = replace_once(
        text,
        "    allPiles = Map.keys root",
        "    sameGroup (Pile a _) (Pile b _) = a == b\n    allPiles = Map.keys root",
    )
    text = replace_once(
        text, "concatMap (0 :) (Map.elems normalized)", "concatMap (0 :) normalized"
    )
    start = text.index("    encoded = Map.fromList")
    end = text.index("    suits =", start)
    text = (
        text[:start]
        + r"""    normalized = concat
      [let values = [map encode (pileCards board p) | p <- piles]
       in if g `elem` symmetric then List.sort values else values
      | piles@(Pile g _ : _) <- keyGroups rules]
"""
        + text[end:]
    )
    return text


def main() -> None:
    """Generate immutable experiment sources and build native/profile binaries."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--variants", nargs="+", choices=VARIANTS, default=DEFAULT_VARIANTS
    )
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--tests", action="store_true")
    args = parser.parse_args()
    common = STUDY / "experiment"
    if not common.exists():
        shutil.copytree(STUDY / "baseline", common)
        for relative, transform in [
            ("src/Solitaire/Engine.hs", engine_source),
            ("internal/Solitaire/Solver/Rules.hs", rules_source),
            ("src/Solitaire/Solver/Beam.hs", beam_source),
        ]:
            path = common / relative
            old = path.read_text()
            new = transform(old)
            path.write_text(new)
            patch = "".join(
                difflib.unified_diff(
                    old.splitlines(True),
                    new.splitlines(True),
                    fromfile=relative,
                    tofile=relative,
                )
            )
            patch_path = STUDY / "patches" / (Path(relative).stem + ".patch")
            patch_path.parent.mkdir(parents=True, exist_ok=True)
            patch_path.write_text(patch)
        app = common / "app/BeamBenchmark.hs"
        content = app.read_text().replace(
            ',number "closure_alternatives" (beamClosureAlternatives result)',
            ',number "closure_alternatives" (beamClosureAlternatives result)\n'
            '            ,number "cache_hits" (beamCacheHits result)\n'
            '            ,number "avoided_closure_scans" (beamAvoidedClosureScans result)\n'
            '            ,number "scheduled_recoveries" (beamScheduledRecoveries result)\n'
            '            ,number "peak_candidates" (beamPeakCandidates result)',
        )
        app.write_text(content)
    manifest = {
        str(p.relative_to(common)): hashlib.sha256(p.read_bytes()).hexdigest()
        for p in sorted(common.rglob("*"))
        if p.is_file()
    }
    (STUDY / "experiment-manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n"
    )
    for variant in args.variants:
        source_root = common
        if "KEY_PLAN" in VARIANTS[variant]:
            source_root = STUDY / "key-plan-source"
            if not source_root.exists():
                shutil.copytree(common, source_root)
                key_path = source_root / "internal/Solitaire/Solver/Rules.hs"
                old_key = key_path.read_text()
                new_key = key_source(old_key)
                key_path.write_text(new_key)
                (STUDY / "patches/KeyPlan.patch").write_text(
                    "".join(
                        difflib.unified_diff(
                            old_key.splitlines(True),
                            new_key.splitlines(True),
                            fromfile="internal/Solitaire/Solver/Rules.hs",
                            tofile="internal/Solitaire/Solver/Rules.hs",
                        )
                    )
                )
                (STUDY / "key-plan-manifest.json").write_text(
                    json.dumps(
                        {
                            str(p.relative_to(source_root)): hashlib.sha256(
                                p.read_bytes()
                            ).hexdigest()
                            for p in sorted(source_root.rglob("*"))
                            if p.is_file()
                        },
                        indent=2,
                    )
                    + "\n"
                )
        build = (
            ROOT
            / "build/next-study"
            / variant
            / ("profile" if args.profile else "native")
        )
        build.mkdir(parents=True, exist_ok=True)
        flags = ["-D" + flag for flag in VARIANTS[variant]]
        executable = "checks" if args.tests else "beam-bench"
        command = [
            "ghc",
            "--make",
            "-O2",
            "-rtsopts",
            "-i",
            f"-i{source_root / 'src'}",
            f"-i{source_root / 'internal'}",
            *flags,
        ]
        if args.profile:
            command += ["-prof", "-fprof-auto"]
        if args.tests:
            command += [f"-i{source_root / 'test'}", str(source_root / "test/Spec.hs")]
        else:
            command += [str(source_root / "app/BeamBenchmark.hs")]
        command += ["-outputdir", str(build), "-o", str(build / executable)]
        print("Building", variant, "profile" if args.profile else "native", flush=True)
        subprocess.run(command, cwd=common, check=True)
        (build / "build.json").write_text(
            json.dumps(
                {
                    "variant": variant,
                    "flags": flags,
                    "command": command,
                    "binary_sha256": hashlib.sha256(
                        (build / executable).read_bytes()
                    ).hexdigest(),
                },
                indent=2,
            )
            + "\n"
        )
        if args.tests:
            subprocess.run([str(build / executable)], check=True, cwd=build)


if __name__ == "__main__":
    main()
