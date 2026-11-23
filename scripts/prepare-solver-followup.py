#!/usr/bin/env python3
"""Freeze and build independent, reproducible solver follow-up prototypes."""
from __future__ import annotations

import argparse
import difflib
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-followup-study"
VARIANTS = {
    "baseline": (),
    "diversity": ("diversity",),
    "session-plan": ("session",),
    "session-threaded": ("session", "thread-plan"),
    "coarse-baseline": ("coarse",),
    "coarse-session": ("coarse", "session"),
    "late-baseline": ("late",),
    "late-session": ("late", "session"),
    "late-auto": ("late", "auto", "automatic-all"),
    "late-diversity": ("late", "diversity"),
    "late-features": ("late", "diversity", "features"),
    "auto-plan": ("auto",),
    "auto-shared": ("auto", "automatic-all"),
    "join-plan": ("join",),
    "mechanics": ("auto", "join"),
    "key-bytes": ("key",),
    "feature-share": ("features",),
    "compact": ("key", "features"),
    "diversity-features": ("diversity", "features"),
    "diversity-compact": ("diversity", "key", "features"),
    "resume-control": ("resume",),
    "portfolio": ("resume", "portfolio"),
    "paged-recovery": ("recovery",),
}
if (STUDY / "selection.json").exists():
    selected = json.loads((STUDY / "selection.json").read_text())
    VARIANTS["selected-speed"] = tuple(selected["speed_flags"])
    VARIANTS["selected-search"] = tuple(selected["combined_flags"])


def replace(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise ValueError(f"Expected one anchor ({text.count(old)}): {old[:100]}")
    return text.replace(old, new, 1)


def measurement_boundary(text: str) -> str:
    # Count search allocation/GC before independent winning-path validation.
    text = replace(text, "          performGC\n          after <- getRTSStats\n", "")
    return replace(text, "          end <- getMonotonicTimeNSec\n",
        "          end <- getMonotonicTimeNSec\n          performGC\n          after <- getRTSStats\n")


def auto_engine(text: str) -> str:
    text = replace(text,
        "data TransitionPlan = TransitionPlan Definition [(Pile, [(Pile, [(MoveLimit, Placement)])])]",
        "data TransitionPlan = TransitionPlan Definition [AutomaticPlan] [(Pile, [(Pile, [(MoveLimit, Placement)])])]")
    text = replace(text, "compileTransitions def root = TransitionPlan def\n",
        "compileTransitions def root = TransitionPlan def (compileAutomatic def root)\n")
    text = replace(text, "plannedTransitions (TransitionPlan def routes) board = draw ++ moves",
        "plannedTransitions (TransitionPlan def auto routes) board = draw ++ moves")
    text = replace(text, "    draw = [(Draw, next) | Right next <- [applyActionWithVacancies def vacancies board Draw]]",
        "    draw = [(Draw, settlePlan auto next) | Right next <- [applyStock (stockRule def) board]]")
    text = replace(text, "[(Move count source target, settle (automatic def)\n",
        "[(Move count source target, settlePlan auto\n")
    return text + r'''

-- Preserve the rule order, pile order, and repeated collection within a pile.
data AutomaticPlan = RevealPlan [Pile] | CollectPlan [Pile] [Pile] Sequence Int Bool

compileAutomatic :: Definition -> Board -> [AutomaticPlan]
compileAutomatic def root = map prepare (automatic def)
  where
    prepare (RevealTop group) = RevealPlan (pilesIn group root)
    prepare (CollectRun source target order count expose) =
      CollectPlan (pilesIn source root) (pilesIn target root) order count expose

settlePlan :: [AutomaticPlan] -> Board -> Board
settlePlan rules board = List.foldl' (flip perform) board rules
  where
    perform (RevealPlan sources) current =
      List.foldl' (flip (Map.adjust reveal)) current sources
    perform (CollectPlan sources targets order count expose) current =
      List.foldl' collect current sources
      where
        collect state pile =
          case (splitAt count (pileCards state pile), find (null . pileCards state) targets) of
            ((entries, remaining), Just destination)
              | count > 0 && length entries == count
              , Just cards <- traverse faceUp entries
              , ordered order (reverse cards) ->
                let rest = if expose then reveal remaining else remaining
                in collect (push destination entries (Map.insert pile rest state)) pile
            _ -> state
    faceUp (Entry Up card) = Just card
    faceUp (Entry Down _) = Nothing
    reveal (entry : rest) = faceAs Up entry : rest
    reveal [] = []
'''


def join_engine(text: str, auto: bool) -> str:
    text = replace(text, ", TransitionPlan, compileTransitions, plannedTransitions",
        ", TransitionPlan, compileTransitions, plannedTransitions, plannedApply")
    old = "data TransitionPlan = TransitionPlan Definition "
    text = replace(text, old, old + "(Map.Map (Pile, Pile) [(MoveLimit, Placement)]) ")
    text = replace(text, "compileTransitions def root = TransitionPlan def ",
        "compileTransitions def root = TransitionPlan def routeMap ") if auto else replace(
        text, "compileTransitions def root = TransitionPlan def\n",
        "compileTransitions def root = TransitionPlan def routeMap\n")
    anchor = "  where piles = Map.keys root\n"
    text = replace(text, anchor,
        "  where\n    piles = Map.keys root\n"
        "    routeMap = Map.fromList [((source, target), matching)\n"
        "      | source <- piles, target <- piles, source /= target\n"
        "      , let matching = matchingRoutes (transfers def) source target\n"
        "      , not (null matching)]\n")
    text = replace(text, "plannedTransitions (TransitionPlan def " + ("auto " if auto else "") + "routes)",
        "plannedTransitions (TransitionPlan def _ " + ("auto " if auto else "") + "routes)")
    pattern = "TransitionPlan def routes " + ("auto " if auto else "") + "_"
    settling = "settlePlan auto" if auto else "settle (automatic def)"
    return text + r'''

-- Partially applying this function shares vacancies across a board's joins.
plannedApply :: TransitionPlan -> Board -> (Action -> Either String Board)
plannedApply (PATTERN) board = apply
  where
    vacancies = countVacancies board
    apply Draw = SETTLING <$> applyStock (stockRule def) board
    apply (Move count source target) = do
      unless (source /= target && all (`Map.member` board) [source, target])
        (Left "Choose two different piles on this board.")
      let (selected, remaining) = splitAt count (pileCards board source)
          matching = Map.findWithDefault [] (source, target) routes
      unless (count > 0 && length selected == count) (Left "Invalid number of cards.")
      cards <- traverse visible selected
      let stack = reverse cards
          movable = filter (\(limit, _) -> fitsLimit vacancies limit board source target stack) matching
      unless (not (null matching)) (Left "This route is unavailable.")
      unless (not (null movable)) (Left "This stack cannot be moved together.")
      case stack of
        bottom : _ -> do
          unless (any (\(_, placement) -> fitsPlacement placement bottom (pileCards board target)) movable)
            (Left "These cards do not fit the destination.")
          pure (SETTLING (moveSelected source target selected remaining board))
        [] -> Left "Choose at least one card."
    visible (Entry Up card) = Right card
    visible (Entry Down _) = Left "Face-down cards cannot be moved."
'''.replace("PATTERN", pattern).replace("SETTLING", settling)


def automatic_apply(text: str) -> str:
    text = replace(text, ", TransitionPlan, compileTransitions, plannedTransitions",
        ", TransitionPlan, compileTransitions, plannedTransitions, automaticApply")
    return text + r'''

-- Reuse the original move validator, sharing only the automatic-rule plan.
automaticApply :: TransitionPlan -> Board -> (Action -> Either String Board)
automaticApply (TransitionPlan def auto _) board = apply
  where
    vacancies = countVacancies board
    apply action = settlePlan auto <$> case action of
      Draw -> applyStock (stockRule def) board
      Move count source target -> applyMove vacancies (transfers def) board count source target
'''


def join_rules(text: str) -> str:
    text = replace(text, "  , bufferPiles :: [Pile]", "  , bufferPiles :: [Pile]\n  , joinPlan :: TransitionPlan")
    text = replace(text, "NoStock}) routes buffers", "NoStock}) routes buffers (compileTransitions def root)")
    text = replace(text, "Right next <- [applyAction (ruleDefinition rules) board action]",
        "Right next <- [applyPlanned action]")
    return replace(text, "    covered (Entry Down _ : _) = True",
        "    applyPlanned = plannedApply (joinPlan rules) board\n    covered (Entry Down _ : _) = True")


def key_rules(text: str) -> str:
    text = replace(text, "ruleKey rules board = Bytes.pack (natural phase ++ concatMap (0 :) normalized)",
        "ruleKey rules board = Bytes.concat (Bytes.pack (natural phase) : concatMap (\\pile -> [Bytes.singleton 0, pile]) normalized)")
    return replace(text, "let values = [map encode (pileCards board p) | p <- piles]",
        "let values = [Bytes.pack (map encode (pileCards board p)) | p <- piles]")


def feature_beam(text: str) -> str:
    text = replace(text, "data Node = Node !Int !Word64",
        "data Node = Node !Int !(Int, Int, Int, Int, Int) !Word64")
    text = text.replace("Node _ ", "Node _ _ ")
    text = replace(text, "Node score tie key", "Node score _ tie key")
    text = replace(text, "profile (Node _ _ _ _ _ _ board _ _) = ruleProfile rules board",
        "profile (Node _ shape _ _ _ _ _ _ _) = shape")
    text = replace(text,
        "preparedNode rules key collected board path steps = Node (ruleScore rules board) tie key",
        "preparedNode rules key collected board path steps = Node score features tie key")
    return replace(text, "    tie = Bytes.foldl'", "    features@(progress, hidden, vacant, adjacent, building) = ruleProfile rules board\n"
        "    score = 1000 * progress - 80 * hidden + 250 * vacant + 80 * adjacent + 3 * building\n    tie = Bytes.foldl'")


def session_internal(text: str) -> str:
    text = replace(text, "  { seen ::", "  { searchPlan :: TransitionPlan\n  , seen ::")
    text = replace(text, "search = Search (Map.singleton", "search = Search (compileTransitions (definition s) board) (Map.singleton")
    return replace(text, "let edges = legalTransitions (definition s) board",
        "let edges = plannedTransitions (searchPlan (searches s Map.! selected s)) board")


def thread_session_plan(text: str) -> str:
    text = replace(text, "cachedTransitions board s\n", "cachedTransitions (searchPlan search) board s\n")
    text = replace(text, "cachedTransitions current s\n", "cachedTransitions (searchPlan search) current s\n")
    text = replace(text, "cachedTransitions :: Board -> Solver", "cachedTransitions :: TransitionPlan -> Board -> Solver")
    text = replace(text, "cachedTransitions board s = case", "cachedTransitions plan board s = case")
    return replace(text, "plannedTransitions (searchPlan (searches s Map.! selected s)) board", "plannedTransitions plan board")


def coarse_internal(text: str) -> str:
    for anchor, label in [
        ("searchKey s board = ", "searchKey"),
        ("advance budget = ", "advance"),
        ("cachedPriority board s = ", "cachedPriority"),
        ("cachedTransitions board s = ", "cachedTransitions"),
        ("entryCount s = ", "entryCount"),
    ]:
        text = replace(text, anchor, anchor + '{-# SCC "' + label + '" #-} ')
    text = replace(text, "updateCache board update s =\n", 'updateCache board update s =\n  {-# SCC "updateCache" #-}\n')
    return replace(text, "trim s\n  | tooMany", 'trim s = {-# SCC "trim" #-} trimInternal s\n\ntrimInternal :: Solver -> Solver\ntrimInternal s\n  | tooMany')


def coarse_engine(text: str) -> str:
    for anchor, label in [
        ("settle rules board = ", "settle"),
        ("legalTransitions def board = ", "legalTransitions"),
        ("compileTransitions def root = ", "compileTransitions"),
        ("plannedTransitions (TransitionPlan def routes) board = ", "plannedTransitions"),
    ]:
        text = replace(text, anchor, anchor + '{-# SCC "' + label + '" #-} ')
    return text


def recovery_beam(text: str) -> str:
    # Retain successive rank slices, rather than only ranks width..3*width.
    # All checkpoint/node/recovery/discrepancy bounds remain explicit.
    text = replace(text, "then filter (not . null) [slice 1, slice 2] else []",
        "then takeWhile (not . null) [slice n | n <- [1 .. 4096 `div` width]] else []")
    text = replace(text, "| otherwise = keep slots room rest",
        "| room > 0 = let shortened = trimFrame room frame in shortened : keep (slots - 1) 0 rest\n"
        "      | otherwise = keep slots room rest\n"
        "    trimFrame room (Recovery d e prefix slices _) =\n"
        "      let retained = fit room slices in Recovery d e prefix retained (sum (map length retained))\n"
        "    fit _ [] = []\n"
        "    fit room _ | room <= 0 = []\n"
        "    fit room (part : rest) = take room part : fit (room - length part) rest")
    return text


def resume_beam(text: str) -> str:
    """Build genuine continuations, yielding between individual successors."""
    text = replace(text, "  , searchBeam, searchBeamWith", "  , searchBeam, searchBeamWith, searchBeamPortfolio")
    text = replace(text, "  , cAlternatives :: !Int", "  , cAllowance :: !Int\n  , cAlternatives :: !Int")
    text = replace(text, "collected 0 0 0 0 (length roots - 1)", "collected 0 0 0 0 budget (length roots - 1)")
    start = text.index("searchBeamWith policy limits def initial =")
    body = text[start:]
    # All loops use the currently granted cumulative allowance, supplied on resume.
    body = body.replace("searchBeamWith policy limits def initial =", "searchBeamSteps policy limits def initial =")
    body = replace(body, "    finish why actions counts = BeamResult why actions",
        "    finish why actions counts = BeamDone (BeamResult why actions")
    body = replace(body, "      (cAlternatives counts)\n", "      (cAlternatives counts))\n")
    body = body.replace("spent counts >= budget", "spent counts >= cAllowance counts")
    body = body.replace("closeRuns rules (budget - spent counts)", "closeRuns rules (cAllowance counts - spent counts)")
    body = replace(body, "    successors depth deviations counts seen rest candidates path steps ((action, raw) : edges) frames =\n      let",
        "    successors depth deviations counts seen rest candidates path steps edges@(_ : _) frames =\n"
        "      BeamYield (spent counts) (\\allowance -> processSuccessor depth deviations\n"
        "        (counts {cAllowance = allowance}) seen rest candidates path steps edges frames)\n"
        "    processSuccessor depth deviations counts seen rest candidates path steps ((action, raw) : edges) frames =\n      let")
    body += "\n    processSuccessor _ _ _ _ _ _ _ _ [] _ = error \"empty successor continuation\"\n"
    # The root closure is suspended too, so two roots cannot overspend the shared budget.
    wrapper = r'''
searchBeamWith policy limits def initial = drain (beamWorkLimit limits) (searchBeamSteps policy limits def initial)
  where
    drain _ (BeamDone result) = result
    drain allowance (BeamYield _ next) = drain allowance (next allowance)

data BeamRun = BeamDone BeamResult | BeamYield !Int (Int -> BeamRun)

searchBeamSteps :: BeamPolicy -> BeamLimits -> Definition -> Board -> BeamRun
'''
    text = text[:start] + wrapper + body
    # Initial root computation is naturally bounded by the full shared initial budget.
    # The second stream is only forced after granting the remaining shared allowance.
    text += r'''

searchBeamPortfolio :: BeamLimits -> Definition -> Board -> BeamResult
searchBeamPortfolio limits def initial = schedule 0 0 4096 0 first second Nothing Nothing
  where
    total = max 0 (beamWorkLimit limits)
    first = searchBeamSteps RankedBeam limits def initial
    second = BeamYield 0 (\allowance -> searchBeamSteps QualityDiverseBeam
      (limits {beamWorkLimit = allowance}) def initial)
    work r = beamBranchExpansions r + beamClosureScans r
    merge a b = b
      { beamBranchExpansions = beamBranchExpansions a + beamBranchExpansions b
      , beamClosureScans = beamClosureScans a + beamClosureScans b
      , beamClosureMoves = beamClosureMoves a + beamClosureMoves b
      , beamGenerated = beamGenerated a + beamGenerated b
      , beamPeakFrontier = beamPeakFrontier a + beamPeakFrontier b
      , beamPeakVisited = beamPeakVisited a + beamPeakVisited b
      , beamBestProgress = max (beamBestProgress a) (beamBestProgress b)
      , beamRecoveries = beamRecoveries a + beamRecoveries b
      , beamRecoveredNodes = beamRecoveredNodes a + beamRecoveredNodes b
      , beamPeakReserve = beamPeakReserve a + beamPeakReserve b
      , beamShorterReplacements = beamShorterReplacements a + beamShorterReplacements b
      , beamClosureAlternatives = beamClosureAlternatives a + beamClosureAlternatives b }
    -- On each switch, materialize a zero-remaining-budget result from the
    -- untouched continuation. This does no new work, and supplies its counters.
    snapshot used run = case run of
      BeamDone r -> r
      BeamYield _ next -> finish used (next used)
    finish used run = case run of
      BeamDone r -> r
      BeamYield _ next -> finish used (next used)
    schedule usedA usedB threshold turn a b finalA finalB
      | usedA + usedB >= total =
          let ra = maybe (snapshot usedA a) id finalA
              rb = maybe (snapshot usedB b) id finalB
              joined = merge ra rb
          in joined {beamStop = if beamStop ra == BeamSolved || beamStop rb == BeamSolved
                then BeamSolved else BeamWorkLimit,
              beamActions = if beamStop ra == BeamSolved then beamActions ra else beamActions rb}
      | turn == 0 = case a of
          BeamDone ra
            | beamStop ra == BeamSolved -> merge (snapshot usedB b) ra
            | otherwise -> case finalB of
                Just rb -> merge ra rb
                Nothing -> schedule (work ra) usedB (usedB + 4096) 1 a b (Just ra) finalB
          BeamYield actual next
            | actual >= threshold && finalB == Nothing ->
                schedule actual usedB (usedB + 4096) 1 a b finalA finalB
            | otherwise -> schedule actual usedB threshold 0
                (next (actual + max 0 (total - actual - usedB))) b finalA finalB
      | otherwise = case b of
          BeamDone rb
            | beamStop rb == BeamSolved -> merge (snapshot usedA a) rb
            | otherwise -> case finalA of
                Just ra -> merge ra rb
                Nothing -> schedule usedA (work rb) (usedA + 4096) 0 a b finalA (Just rb)
          BeamYield actual next
            | actual >= threshold && finalA == Nothing ->
                schedule usedA actual (usedA + 4096) 0 a b finalA finalB
            | otherwise -> schedule usedA actual threshold 1 a
                (next (actual + max 0 (total - usedA - actual))) finalA finalB
'''
    return text


def prepare(variant: str) -> Path:
    flags = VARIANTS[variant]
    baseline = STUDY / "baseline"
    if not baseline.exists():
        baseline.mkdir(parents=True)
        for name in ("src", "internal", "app", "test"):
            shutil.copytree(ROOT / name, baseline / name)
        shutil.copy2(ROOT / "solitire-hs.cabal", baseline)
        manifest = {str(p.relative_to(baseline)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(baseline.rglob("*")) if p.is_file()}
        (STUDY / "baseline-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    source = STUDY / "sources" / variant
    contents = {str(p.relative_to(baseline)): p.read_text()
        for p in baseline.rglob("*") if p.is_file()}
    engine = contents["src/Solitaire/Engine.hs"]
    rules = contents["internal/Solitaire/Solver/Rules.hs"]
    beam = contents["src/Solitaire/Solver/Beam.hs"]
    internal = contents["internal/Solitaire/Solver/Internal.hs"]
    app = measurement_boundary(contents["app/BeamBenchmark.hs"])
    beam = replace(beam, "RankedBeam | DiverseBeam", "RankedBeam | DiverseBeam | QualityDiverseBeam")
    if "auto" in flags:
        engine = auto_engine(engine)
    if "join" in flags:
        engine = join_engine(engine, "auto" in flags)
        rules = join_rules(rules)
    if "automatic-all" in flags:
        engine = automatic_apply(engine)
        rules = join_rules(rules).replace("plannedApply (joinPlan rules)", "automaticApply (joinPlan rules)")
    if "key" in flags:
        rules = key_rules(rules)
    if "features" in flags:
        beam = feature_beam(beam)
    if "session" in flags:
        internal = session_internal(internal)
    if "thread-plan" in flags:
        internal = thread_session_plan(internal)
    if "coarse" in flags:
        internal = coarse_internal(internal)
        engine = coarse_engine(engine)
    if "recovery" in flags:
        beam = recovery_beam(beam)
    if "resume" in flags:
        beam = resume_beam(beam)
    if "diversity" in flags:
        app = replace(app, '("beam", RankedBeam)', '("beam", QualityDiverseBeam)')
    if "portfolio" in flags:
        app = replace(app, "searchBeamWith policy (BeamLimits work width depth) def initial",
            "searchBeamPortfolio (BeamLimits work width depth) def initial")
    contents.update({"src/Solitaire/Engine.hs": engine,
        "internal/Solitaire/Solver/Rules.hs": rules,
        "src/Solitaire/Solver/Beam.hs": beam,
        "internal/Solitaire/Solver/Internal.hs": internal,
        "app/Benchmark.hs": measurement_boundary(contents["app/Benchmark.hs"]),
        "app/BeamBenchmark.hs": app})
    for name, content in contents.items():
        path = source / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists() and path.read_text() != content and (source / "SEALED").exists():
            raise ValueError(f"Refusing to overwrite changed frozen source: {path}")
        path.write_text(content)
    patch = "".join("".join(difflib.unified_diff((baseline / name).read_text().splitlines(True),
        content.splitlines(True), fromfile=name, tofile=name)) for name, content in sorted(contents.items()))
    (STUDY / "patches").mkdir(exist_ok=True)
    (STUDY / "patches" / f"{variant}.patch").write_text(patch)
    manifest = {name: hashlib.sha256(content.encode()).hexdigest() for name, content in sorted(contents.items())}
    (source / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return source


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--variants", nargs="+", choices=VARIANTS, default=list(VARIANTS))
    parser.add_argument("--profile", action="store_true")
    parser.add_argument("--tests", action="store_true")
    parser.add_argument("--ordinary", action="store_true")
    args = parser.parse_args()
    for variant in args.variants:
        source = prepare(variant)
        mode = "profile" if args.profile else "native"
        executable = "checks" if args.tests else "ordinary-bench" if args.ordinary else "beam-bench"
        output = ROOT / "build/followup-study" / variant / mode / executable
        output.parent.mkdir(parents=True, exist_ok=True)
        app = source / ("test/Spec.hs" if args.tests else "app/Benchmark.hs" if args.ordinary else "app/BeamBenchmark.hs")
        build = output.parent / ("test-obj" if args.tests else "ordinary-obj" if args.ordinary else "beam-obj")
        command = ["ghc", "--make", "-O2", "-rtsopts", "-i", f"-i{source / 'src'}",
            f"-i{source / 'internal'}", f"-i{source / 'test'}", str(app),
            "-outputdir", str(build), "-o", str(output)]
        if args.profile:
            flags = VARIANTS[variant]
            command[2:2] = ["-prof"] + (["-fprof-late"] if "late" in flags else [] if "coarse" in flags else ["-fprof-auto"])
        print("Building", variant, executable, mode, flush=True)
        subprocess.run(command, cwd=source, check=True)
        output.with_suffix(".build.json").write_text(json.dumps({"command": command,
            "source_manifest_sha256": hashlib.sha256((source / "manifest.json").read_bytes()).hexdigest(),
            "binary_sha256": hashlib.sha256(output.read_bytes()).hexdigest()}, indent=2) + "\n")
        if args.tests:
            subprocess.run([str(output)], cwd=output.parent, check=True)


if __name__ == "__main__":
    main()
