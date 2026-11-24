{-# LANGUAGE BangPatterns #-}
-- | Rule-driven beam search. Features, closure and stock phases are compiled
-- from the definition; pruning sacrifices completeness and shortest paths.
module Solitaire.Solver.Beam
  ( BeamLimits(..), defaultBeamLimits, BeamPolicy(..), BeamStop(..), BeamResult(..)
  , BeamSearch, BeamProgress(..), newBeamSearch, newBeamSearchWith, advanceBeamSearch
  , searchBeam, searchBeamWith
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

-- | QualityDiverseBeam keeps greedy closure and diversifies feature profiles.
-- RankedBeam retains score order; DiverseBeam also offers pre-closure boards.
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

data Node = Node !Int !RuleProfile !Word64 !Bytes.ByteString !Int !Int !Board ![Action] !Int
data Counts = Counts
  { cBranches :: !Int, cScans :: !Int, cMoves :: !Int, cGenerated :: !Int
  , cFrontier :: !Int, cVisited :: !Int, cProgress :: !Int
  , cRecoveries :: !Int, cRecovered :: !Int, cReserve :: !Int
  , cShorter :: !Int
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

-- A work boundary suspends before a branch enumeration or closure scan.
-- Continuations retain partial closures and layers, so slices never restart work.
data Work a = Done a | Spend (Work a)

instance Functor Work where
  fmap f (Done value) = Done (f value)
  fmap f (Spend next) = Spend (fmap f next)

instance Applicative Work where
  pure = Done
  Done f <*> value = fmap f value
  Spend next <*> value = Spend (next <*> value)

instance Monad Work where
  Done value >>= next = next value
  Spend work >>= next = Spend (work >>= next)

-- | An immutable suspended search. Use the returned state after each slice.
data BeamSearch = BeamSearch !Int (Work BeamResult)

data BeamProgress = BeamSearching !Int | BeamFinished !BeamResult
  deriving (Eq, Show)

newBeamSearch :: BeamLimits -> Definition -> Board -> BeamSearch
newBeamSearch = newBeamSearchWith QualityDiverseBeam

newBeamSearchWith :: BeamPolicy -> BeamLimits -> Definition -> Board -> BeamSearch
newBeamSearchWith policy limits def board = BeamSearch 0 (searchWork policy limits def board)

-- | Spend at most the supplied additional work units. Zero work can still
-- observe an already-won root or a result reached by the previous slice.
advanceBeamSearch :: Int -> BeamSearch -> (BeamProgress, BeamSearch)
advanceBeamSearch allowance (BeamSearch used work) = go (max 0 allowance) used work
  where
    go remaining !spent task = case task of
      Done result -> (BeamFinished result, BeamSearch spent task)
      Spend next
        | remaining == 0 -> (BeamSearching spent, BeamSearch spent task)
        | otherwise -> go (remaining - 1) (spent + 1) next

-- Closure is a heuristic, not an automatic game rule. Even a no-op scan spends
-- work. A slice may stop between scans without losing its board or action path.
closeRuns :: SearchRules -> Int -> Board -> [Action] -> Work (Board, [Action], Int, Int, Bool)
closeRuns rules allowance = go (max 0 allowance) 0 0
  where
    go remaining !scans !moves board path
      | won (ruleDefinition rules) board = pure (board, path, scans, moves, True)
      | remaining == 0 = pure (board, path, scans, moves, False)
      | otherwise = Spend $
          case List.sortOn (\(priority, _, _) -> negate priority) (ruleJoins rules board) of
            [] -> pure (board, path, scans + 1, moves, True)
            (_, action, next) : _ -> go (remaining - 1) (scans + 1) (moves + 1) next (action : path)

node :: SearchRules -> Board -> [Action] -> Int -> Node
node rules board path steps = preparedNode rules (ruleKey rules board)
  (goalProgress (ruleDefinition rules) board) board path steps

preparedNode :: SearchRules -> Bytes.ByteString -> Int -> Board -> [Action] -> Int -> Node
preparedNode rules key collected board path steps = Node score features tie key
  (rulePhase rules board) collected board path steps
  where
    features = ruleProfile rules board
    score = scoreProfile features
    tie = Bytes.foldl' (\h x -> (h `xor` fromIntegral x) * 1099511628211) 2 key

-- Work counts both full legalTransitions enumerations and greedy closure scans.
-- It is stricter than counting only beam-node expansions. Depth counts beam
-- layers, while returned action counts include every committed closure move.
searchBeam :: BeamLimits -> Definition -> Board -> BeamResult
searchBeam = searchBeamWith QualityDiverseBeam

searchBeamWith :: BeamPolicy -> BeamLimits -> Definition -> Board -> BeamResult
searchBeamWith policy limits def initial = finish (newBeamSearchWith policy limits def initial)
  where
    finish search = case advanceBeamSearch maxBound search of
      (BeamFinished result, _) -> result
      (_, next) -> finish next

searchWork :: BeamPolicy -> BeamLimits -> Definition -> Board -> Work BeamResult
searchWork policy limits def initial = do
  (board, path, scans, moves, closed) <- closeRuns rules budget initial []
  let root@(Node _ _ _ key _ collected _ _ _) = node rules board path moves
      roots = root : [node rules initial [] 0 | policy == DiverseBeam, moves > 0,
        ruleKey rules initial /= key]
      counts = Counts 0 scans moves 0 (length roots) (length roots) collected 0 0 0 0 (length roots - 1)
  if won def board then finish BeamSolved (Just (reverse path)) counts
  else if not closed then finish BeamWorkLimit Nothing counts
  else layers 0 0 counts (addKeys Map.empty roots) roots []
  where
    rules = compileRules def initial
    transitionPlan = ruleTransitionPlan rules
    budget = max 0 (beamWorkLimit limits)
    width = max 1 (beamWidth limits)
    depthLimit = max 0 (beamDepthLimit limits)
    spent counts = cBranches counts + cScans counts
    finish why actions counts = pure (BeamResult why actions
      (cBranches counts) (cScans counts) (cMoves counts) (cGenerated counts)
      (cFrontier counts) (cVisited counts) (cProgress counts)
      (cRecoveries counts) (cRecovered counts) (cReserve counts)
      (cShorter counts)
      (cAlternatives counts))

    addKeys = List.foldl' (\seen (Node _ _ _ key _ _ _ _ steps) -> Map.insertWith min key steps seen)
    offer counts seen candidates board actions arrival =
      let key = ruleKey rules board
          old = Map.lookup key candidates
          dominated = maybe False (<= arrival) (Map.lookup key seen) ||
            maybe False (\(Node _ _ _ _ _ _ _ _ g) -> g <= arrival) old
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
              profile (Node _ shape _ _ _ _ _ _ _) = shape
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
      | spent counts >= budget = finish BeamWorkLimit Nothing counts
      | null ready || depth >= depthLimit = recover counts frames
      | otherwise = expandLayer depth deviations counts seen ready Map.empty frames

    expandLayer depth deviations counts seen [] candidates frames =
      let grouped = Map.fromListWith (++)
            [(phase, [candidate]) | candidate@(Node _ _ _ _ phase _ _ _ _) <- Map.elems candidates]
          priority (Node score _ tie key _ _ _ _ _) = (negate score, tie, key)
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
    expandLayer depth deviations counts seen (Node _ _ _ key _ _ board path steps : rest) candidates frames
      | spent counts >= budget = finish BeamWorkLimit Nothing counts
      | maybe False (< steps) (Map.lookup key seen) =
          expandLayer depth deviations counts seen rest candidates frames
      | otherwise = Spend $
          let edges = plannedTransitions transitionPlan board
              updated = counts {cBranches = cBranches counts + 1,
                cGenerated = cGenerated counts + length edges}
          in successors depth deviations updated seen rest candidates path steps edges frames

    successors depth deviations counts seen rest candidates _ _ [] frames =
      expandLayer depth deviations counts seen rest candidates frames
    successors depth deviations counts seen rest candidates path steps ((action, raw) : edges) frames = do
      (board, actions, addedScans, addedMoves, closed) <-
        closeRuns rules (budget - spent counts) raw (action : path)
      let collected = goalProgress def board
          updated = counts {cScans = cScans counts + addedScans,
            cMoves = cMoves counts + addedMoves, cProgress = max (cProgress counts) collected}
      if won def board then finish BeamSolved (Just (reverse actions)) updated
         else if not closed then finish BeamWorkLimit Nothing updated
         else let (pending, counted, _) = offer updated seen candidates board actions (steps + 1 + addedMoves)
                  (alternatives, counted', accepted) =
                    if policy == DiverseBeam && addedMoves > 0
                    then offer counted seen pending raw (action : path) (steps + 1)
                    else (pending, counted, False)
                  finalCounts = counted' {cAlternatives = cAlternatives counted' + fromEnum accepted}
              in successors depth deviations finalCounts seen rest alternatives path steps edges frames
