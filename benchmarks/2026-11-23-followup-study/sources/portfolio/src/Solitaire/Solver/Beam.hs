{-# LANGUAGE BangPatterns #-}
-- | Rule-driven beam search. Features, closure and stock phases are compiled
-- from the definition; pruning sacrifices completeness and shortest paths.
module Solitaire.Solver.Beam
  ( BeamLimits(..), defaultBeamLimits, BeamPolicy(..), BeamStop(..), BeamResult(..)
  , searchBeam, searchBeamWith, searchBeamPortfolio
  ) where

import Data.Bits (xor)
import qualified Data.ByteString as Bytes
import qualified Data.List as List
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Word (Word64)
import Solitaire.Engine
import Solitaire.Solver.Rules

data BeamLimits = BeamLimits
  { beamWorkLimit :: !Int, beamWidth :: !Int, beamDepthLimit :: !Int }
  deriving (Eq, Show)

defaultBeamLimits :: BeamLimits
defaultBeamLimits = BeamLimits 500000 64 500

data BeamPolicy = RankedBeam | DiverseBeam | QualityDiverseBeam deriving (Eq, Show)

data BeamStop = BeamSolved | BeamWorkLimit | BeamPruned
  deriving (Eq, Show)

data BeamResult = BeamResult
  { beamStop :: !BeamStop, beamActions :: Maybe [Action]
  , beamBranchExpansions :: !Int, beamClosureScans :: !Int
  , beamClosureMoves :: !Int, beamGenerated :: !Int
  , beamPeakFrontier :: !Int, beamPeakVisited :: !Int
  , beamBestProgress :: !Int
  , beamRecoveries :: !Int, beamRecoveredNodes :: !Int, beamPeakReserve :: !Int
  , beamShorterReplacements :: !Int
  , beamClosureAlternatives :: !Int
  } deriving (Eq, Show)

data Node = Node !Int !Word64 !Bytes.ByteString !Int !Int !Board ![Action] !Int
data Counts = Counts
  { cBranches :: !Int, cScans :: !Int, cMoves :: !Int, cGenerated :: !Int
  , cFrontier :: !Int, cVisited :: !Int, cProgress :: !Int
  , cRecoveries :: !Int, cRecovered :: !Int, cReserve :: !Int
  , cShorter :: !Int
  , cAllowance :: !Int
  , cAlternatives :: !Int
  }

-- A bounded discrepancy checkpoint stores already generated alternate slices.
-- Its prefix visited set excludes the abandoned descendants, allowing recovery.
-- This is deliberately incomplete: two deviations, two alternate slices,
-- at most 32 checkpoints / 4096 reserved nodes, and the ordinary work limit.
data Recovery = Recovery !Int !Int !(Map.Map Bytes.ByteString Int) [[Node]] !Int

reserveCost :: Recovery -> Int
reserveCost (Recovery _ _ _ _ size) = size

boundRecovery :: [Recovery] -> [Recovery]
boundRecovery = keep 32 4096
  where
    keep :: Int -> Int -> [Recovery] -> [Recovery]
    keep _ _ [] = []
    keep slots room (frame : rest)
      | slots <= 0 = []
      | reserveCost frame <= room = frame : keep (slots - 1) (room - reserveCost frame) rest
      | otherwise = keep slots room rest

-- Closure is a heuristic inferred from CollectRun sequences. It spends a
-- scan even when no join is available; the work allowance also bounds cycles
-- in definitions whose automatic rules are not monotonic.
closeRuns :: SearchRules -> Int -> Board -> [Action] -> (Board, [Action], Int, Int, Bool)
closeRuns rules allowance = go (max 0 allowance) 0 0
  where
    go remaining !scans !moves board path
      | won (ruleDefinition rules) board = (board, path, scans, moves, True)
      | remaining == 0 = (board, path, scans, moves, False)
      | otherwise = case List.sortOn (\(priority, _, _) -> negate priority) (ruleJoins rules board) of
          [] -> (board, path, scans + 1, moves, True)
          (_, action, next) : _ -> go (remaining - 1) (scans + 1) (moves + 1) next (action : path)

node :: SearchRules -> Board -> [Action] -> Int -> Node
node rules board path steps = preparedNode rules (ruleKey rules board)
  (goalProgress (ruleDefinition rules) board) board path steps

preparedNode :: SearchRules -> Bytes.ByteString -> Int -> Board -> [Action] -> Int -> Node
preparedNode rules key collected board path steps = Node (ruleScore rules board) tie key
  (rulePhase rules board) collected board path steps
  where
    tie = Bytes.foldl' (\h x -> (h `xor` fromIntegral x) * 1099511628211) 2 key

-- Work counts both full legalTransitions enumerations and greedy closure scans.
-- It is stricter than counting only beam-node expansions. Depth counts beam
-- layers, while returned action counts include every committed closure move.
searchBeam :: BeamLimits -> Definition -> Board -> BeamResult
searchBeam = searchBeamWith RankedBeam

searchBeamWith :: BeamPolicy -> BeamLimits -> Definition -> Board -> BeamResult

searchBeamWith policy limits def initial = drain (beamWorkLimit limits) (searchBeamSteps policy limits def initial)
  where
    drain _ (BeamDone result) = result
    drain allowance (BeamYield _ next) = drain allowance (next allowance)

data BeamRun = BeamDone BeamResult | BeamYield !Int (Int -> BeamRun)

searchBeamSteps :: BeamPolicy -> BeamLimits -> Definition -> Board -> BeamRun
searchBeamSteps policy limits def initial =
  let (board, path, scans, moves, closed) = closeRuns rules budget initial []
      root@(Node _ _ key _ collected _ _ _) = node rules board path moves
      roots = root : [node rules initial [] 0 | policy == DiverseBeam, moves > 0,
        ruleKey rules initial /= key]
      counts = Counts 0 scans moves 0 (length roots) (length roots) collected 0 0 0 0 budget (length roots - 1)
  in if won def board then finish BeamSolved (Just (reverse path)) counts
     else if not closed then finish BeamWorkLimit Nothing counts
     else layers 0 0 counts (addKeys Map.empty roots) roots []
  where
    rules = compileRules def initial
    transitionPlan = compileTransitions def initial
    budget = max 0 (beamWorkLimit limits)
    width = max 1 (beamWidth limits)
    depthLimit = max 0 (beamDepthLimit limits)
    spent counts = cBranches counts + cScans counts
    finish why actions counts = BeamDone (BeamResult why actions
      (cBranches counts) (cScans counts) (cMoves counts) (cGenerated counts)
      (cFrontier counts) (cVisited counts) (cProgress counts)
      (cRecoveries counts) (cRecovered counts) (cReserve counts)
      (cShorter counts)
      (cAlternatives counts))

    addKeys = List.foldl' (\seen (Node _ _ key _ _ _ _ steps) -> Map.insertWith min key steps seen)
    offer counts seen candidates board actions arrival =
      let key = ruleKey rules board
          old = Map.lookup key candidates
          dominated = maybe False (<= arrival) (Map.lookup key seen) ||
            maybe False (\(Node _ _ _ _ _ _ _ g) -> g <= arrival) old
          improved = Map.member key seen || Map.member key candidates
      in if dominated then (candidates, counts, False) else
           (Map.insert key (preparedNode rules key (goalProgress def board) board actions arrival) candidates,
            counts {cShorter = cShorter counts + fromEnum improved}, True)

    -- Retain the best half, then prefer as-yet unrepresented feature profiles.
    -- The profile never substitutes for a collision-free state key.
    diverseOrder sorted
      | policy == RankedBeam = sorted
      | otherwise =
          let (quality, remaining) = splitAt (max 1 (width `div` 2)) sorted
              profile (Node _ _ _ _ _ board _ _) = ruleProfile rules board
              choose (known, novel, duplicates) candidate =
                let shape = profile candidate in
                if Set.member shape known then (known, novel, candidate : duplicates)
                else (Set.insert shape known, candidate : novel, duplicates)
              (_, fresh, repeated) = List.foldl' choose
                (Set.fromList (map profile quality), [], []) remaining
          in quality ++ reverse fresh ++ reverse repeated
    recover counts [] = finish BeamPruned Nothing counts
    recover counts _ | cRecoveries counts >= 32 = finish BeamPruned Nothing counts
    recover counts (Recovery depth deviations prefix alternatives _ : rest) = case alternatives of
      [] -> recover counts rest
      next : pending ->
        let frames = if null pending then rest else
              Recovery depth deviations prefix pending (sum (map length pending)) : rest
            seen = addKeys prefix next
            updated = counts {cRecoveries = cRecoveries counts + 1,
              cRecovered = cRecovered counts + length next,
              cFrontier = max (cFrontier counts) (length next),
              cVisited = max (cVisited counts) (Map.size seen)}
        in layers depth deviations updated seen next frames

    layers !depth !deviations !counts !seen ready frames
      | spent counts >= cAllowance counts = finish BeamWorkLimit Nothing counts
      | null ready || depth >= depthLimit = recover counts frames
      | otherwise = expandLayer depth deviations counts seen ready Map.empty frames

    expandLayer depth deviations counts seen [] candidates frames =
      let grouped = Map.fromListWith (++)
            [(phase, [candidate]) | candidate@(Node _ _ _ phase _ _ _ _) <- Map.elems candidates]
          priority (Node score tie key _ _ _ _ _) = (negate score, tie, key)
          sorted = map (diverseOrder . List.sortOn priority) (Map.elems grouped)
          slice n = concatMap (take width . drop (n * width)) sorted
          next = slice 0
          alternatives = if deviations < 2 && depth `mod` 4 == 0 && depth + 1 < depthLimit
            then filter (not . null) [slice 1, slice 2] else []
          saved = if null alternatives then frames else boundRecovery
            (Recovery (depth + 1) (deviations + 1) seen alternatives
              (sum (map length alternatives)) : frames)
          seen' = addKeys seen next
          updated = counts {cFrontier = max (cFrontier counts) (length next),
            cVisited = max (cVisited counts) (Map.size seen'),
            cReserve = max (cReserve counts) (sum (map reserveCost saved))}
      in layers (depth + 1) deviations updated seen' next saved
    expandLayer depth deviations counts seen (Node _ _ key _ _ board path steps : rest) candidates frames
      | spent counts >= cAllowance counts = finish BeamWorkLimit Nothing counts
      | maybe False (< steps) (Map.lookup key seen) =
          expandLayer depth deviations counts seen rest candidates frames
      | otherwise =
          let edges = plannedTransitions transitionPlan board
              updated = counts {cBranches = cBranches counts + 1,
                cGenerated = cGenerated counts + length edges}
          in successors depth deviations updated seen rest candidates path steps edges frames

    successors depth deviations counts seen rest candidates _ _ [] frames =
      expandLayer depth deviations counts seen rest candidates frames
    successors depth deviations counts seen rest candidates path steps edges@(_ : _) frames =
      BeamYield (spent counts) (\allowance -> processSuccessor depth deviations
        (counts {cAllowance = allowance}) seen rest candidates path steps edges frames)
    processSuccessor depth deviations counts seen rest candidates path steps ((action, raw) : edges) frames =
      let (board, actions, addedScans, addedMoves, closed) =
            closeRuns rules (cAllowance counts - spent counts) raw (action : path)
          collected = goalProgress def board
          updated = counts {cScans = cScans counts + addedScans,
            cMoves = cMoves counts + addedMoves, cProgress = max (cProgress counts) collected}
      in if won def board then finish BeamSolved (Just (reverse actions)) updated
         else if not closed then finish BeamWorkLimit Nothing updated
         else let (pending, counted, _) = offer updated seen candidates board actions (steps + 1 + addedMoves)
                  (alternatives, counted', accepted) =
                    if policy == DiverseBeam && addedMoves > 0
                    then offer counted seen pending raw (action : path) (steps + 1)
                    else (pending, counted, False)
                  finalCounts = counted' {cAlternatives = cAlternatives counted' + fromEnum accepted}
              in successors depth deviations finalCounts seen rest alternatives path steps edges frames

    processSuccessor _ _ _ _ _ _ _ _ [] _ = error "empty successor continuation"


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
