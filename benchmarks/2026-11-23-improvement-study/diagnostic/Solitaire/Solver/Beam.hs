{-# LANGUAGE BangPatterns #-}
-- | Rule-driven beam search. Features, closure and stock phases are compiled
-- from the definition; pruning sacrifices completeness and shortest paths.
module Solitaire.Solver.Beam
  ( BeamLimits(..), defaultBeamLimits, BeamStop(..), BeamResult(..)
  , searchBeam
  ) where

import Data.Bits (xor)
import qualified Data.ByteString as Bytes
import qualified Data.List as List
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Word (Word64)
import Debug.Trace (trace)
import Solitaire.Engine
import Solitaire.Solver.Rules

data BeamLimits = BeamLimits
  { beamWorkLimit :: !Int, beamWidth :: !Int, beamDepthLimit :: !Int }
  deriving (Eq, Show)

defaultBeamLimits :: BeamLimits
defaultBeamLimits = BeamLimits 500000 64 500

data BeamStop = BeamSolved | BeamWorkLimit | BeamPruned
  deriving (Eq, Show)

data BeamResult = BeamResult
  { beamStop :: !BeamStop, beamActions :: Maybe [Action]
  , beamBranchExpansions :: !Int, beamClosureScans :: !Int
  , beamClosureMoves :: !Int, beamGenerated :: !Int
  , beamPeakFrontier :: !Int, beamPeakVisited :: !Int
  , beamBestProgress :: !Int
  } deriving (Eq, Show)

data Node = Node !Int !Word64 !Bytes.ByteString !Int !Int !Board ![Action]
data Counts = Counts !Int !Int !Int !Int !Int !Int !Int !Int !Int !Int !Int !Int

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

node :: SearchRules -> Board -> [Action] -> Node
node rules board path = Node (ruleScore rules board) tie key (rulePhase rules board)
  (goalProgress (ruleDefinition rules) board) board path
  where
    key = ruleKey rules board
    tie = Bytes.foldl' (\h x -> (h `xor` fromIntegral x) * 1099511628211) 2 key

-- Work counts both full legalTransitions enumerations and greedy closure scans.
-- It is stricter than counting only beam-node expansions. Depth counts beam
-- layers, while returned action counts include every committed closure move.
searchBeam :: BeamLimits -> Definition -> Board -> BeamResult
searchBeam limits def initial =
  let (board, path, scans, moves, closed) = closeRuns rules budget initial []
      root@(Node _ _ key _ collected _ _) = node rules board path
      counts = Counts 0 scans moves 0 1 1 collected 0 0 0 0 0
  in if won def board then finish BeamSolved (Just (reverse path)) counts
     else if not closed then finish BeamWorkLimit Nothing counts
     else layers 0 counts (Set.singleton key) [root]
  where
    rules = compileRules def initial
    budget = max 0 (beamWorkLimit limits)
    width = max 1 (beamWidth limits)
    depthLimit = max 0 (beamDepthLimit limits)
    spent (Counts branches scans _ _ _ _ _ _ _ _ _ _) = branches + scans
    finish why actions (Counts branches scans moves generated pf pv progress processed seenHits collisions shorter discarded) =
      trace ("DIAG " ++ show (processed, seenHits, collisions, shorter, discarded)) $
        BeamResult why actions branches scans moves generated pf pv progress

    layers !depth !counts !seen ready
      | spent counts >= budget = finish BeamWorkLimit Nothing counts
      | null ready || depth >= depthLimit = finish BeamPruned Nothing counts
      | otherwise = expandLayer depth counts seen ready Map.empty

    expandLayer depth counts seen [] candidates =
      let grouped = Map.fromListWith (++)
            [(phase, [candidate]) | candidate@(Node _ _ _ phase _ _ _) <- Map.elems candidates]
          priority (Node score tie _ _ _ _ _) = (negate score, tie)
          next = concatMap (take width . List.sortOn priority) (Map.elems grouped)
          seen' = List.foldl' (\s (Node _ _ key _ _ _ _) -> Set.insert key s) seen next
          Counts branches scans moves generated pf pv progress processed seenHits collisions shorter discarded = counts
          updated = Counts branches scans moves generated (max pf (length next))
            (max pv (Set.size seen')) progress processed seenHits collisions shorter
              (discarded + Map.size candidates - length next)
      in layers (depth + 1) updated seen' next
    expandLayer depth counts seen (Node _ _ _ _ _ board path : rest) candidates
      | spent counts >= budget = finish BeamWorkLimit Nothing counts
      | otherwise =
          let edges = legalTransitions def board
              Counts branches scans moves generated pf pv progress processed seenHits collisions shorter discarded = counts
              updated = Counts (branches + 1) scans moves (generated + length edges) pf pv progress
                processed seenHits collisions shorter discarded
          in successors depth updated seen rest candidates path edges

    successors depth counts seen rest candidates _ [] =
      expandLayer depth counts seen rest candidates
    successors depth counts seen rest candidates path ((action, raw) : edges) =
      let (board, actions, addedScans, addedMoves, closed) =
            closeRuns rules (budget - spent counts) raw (action : path)
          candidate@(Node _ _ key _ collected _ _) = node rules board actions
          Counts branches scans moves generated pf pv progress processed seenHits collisions shorter discarded = counts
          updated = Counts branches (scans + addedScans) (moves + addedMoves)
            generated pf pv (max progress collected) (processed + 1)
            (seenHits + fromEnum (Set.member key seen))
            (collisions + fromEnum (Map.member key candidates))
            (shorter + fromEnum (case Map.lookup key candidates of
              Just (Node _ _ _ _ _ _ oldPath) -> length actions < length oldPath
              Nothing -> False)) discarded
      in if won def board then finish BeamSolved (Just (reverse actions)) updated
         else if not closed then finish BeamWorkLimit Nothing updated
         else let pending = if Set.member key seen then candidates
                            else Map.insertWith (\_ old -> old) key candidate candidates
              in successors depth updated seen rest pending path edges
