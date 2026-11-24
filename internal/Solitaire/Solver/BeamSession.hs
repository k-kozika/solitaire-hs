{-# LANGUAGE BangPatterns #-}
-- | Bounded, immutable beam sessions for the Wasm worker. Roots have independent
-- searches; only replay-verified winning suffixes are shared between roots.
module Solitaire.Solver.BeamSession (Solver, newSolver, selectBoard, advance, solve) where

import qualified Data.List as List
import qualified Data.Map.Strict as Map
import Solitaire.Engine
import Solitaire.Solver.Beam
import Solitaire.Solver.Internal (SearchProgress(..), SearchResult(..))

data Search = Pending !Integer !Int BeamSearch | Complete !Integer !Int SearchResult
data Proof = Proof !Int !Integer [Action]
data Solver = Solver
  { definition :: Definition, selected :: Board
  , searches :: !(Map.Map Board Search)
  , proofs :: !(Map.Map Board Proof), proofOrder :: !(Map.Map Integer Board)
  , clock :: !Integer
  }

newSolver :: Definition -> Board -> Solver
newSolver def board = selectBoard board (Solver def board Map.empty Map.empty Map.empty 0)

age :: Search -> Integer
age (Pending stamp _ _) = stamp
age (Complete stamp _ _) = stamp

work :: Search -> Int
work (Pending _ used _) = used
work (Complete _ used _) = used

touch :: Integer -> Search -> Search
touch stamp (Pending _ used search) = Pending stamp used search
touch stamp (Complete _ used result) = Complete stamp used result

selectBoard :: Board -> Solver -> Solver
selectBoard board s = trim s {selected = board, clock = clock s + 1,
  searches = Map.insert board entry (searches s)}
  where
    entry = case Map.lookup board (searches s) of
      Just existing -> touch (clock s) existing
      Nothing -> case Map.lookup board (proofs s) of
        Just (Proof _ _ actions) -> Complete (clock s) 0 (Solved actions)
        Nothing -> Pending (clock s) 0 (newBeamSearch defaultBeamLimits (definition s) board)

-- A slice counts the same work as searchBeam, including no-op closure scans.
-- Pruning or reaching the total beam allowance is terminal but inconclusive.
advance :: Int -> Solver -> (SearchProgress, Solver)
advance allowance s =
  let active = searches s Map.! selected s
      done result used current =
        (Finished result used, trim current {clock = clock current + 1,
          searches = Map.insert (selected s) (Complete (clock current) used result) (searches current)})
  in case Map.lookup (selected s) (proofs s) of
    Just (Proof _ _ actions) -> done (Solved actions) (work active) s
    Nothing -> case active of
      Complete _ used result -> done result used s
      Pending _ _ search -> case advanceBeamSearch allowance search of
        (BeamSearching used, next) ->
          (Searching used, trim s {clock = clock s + 1,
            searches = Map.insert (selected s) (Pending (clock s) used next) (searches s)})
        (BeamFinished result, _) ->
          let used = beamBranchExpansions result + beamClosureScans result
          in case beamActions result of
            Just actions -> done (Solved actions) used (saveSolution actions s)
            Nothing -> done LimitReached used s

solve :: Int -> Definition -> Board -> SearchResult
solve allowance def board = case beamActions result of
  Just actions -> Solved actions
  Nothing -> LimitReached
  where result = searchBeam (defaultBeamLimits {beamWorkLimit = max 0 allowance}) def board

-- Keep eight roots, evicting whole inactive searches oldest first. A second
-- bound limits cumulative work of retained pending roots to one full search.
-- Completed roots release their continuation and all frontier/visited state.
trim :: Solver -> Solver
trim s
  | Map.size (searches s) <= 8 && pendingWork <= beamWorkLimit defaultBeamLimits = s
  | otherwise = case List.sortOn (age . snd)
      (Map.toList (Map.delete (selected s) (searches s))) of
        [] -> s
        (board, _) : _ -> trim s {searches = Map.delete board (searches s)}
  where
    pendingWork = Map.foldl' (\total entry -> total + case entry of
      Pending _ used _ -> used
      Complete _ _ _ -> 0) (0 :: Int) (searches s)

saveSolution :: [Action] -> Solver -> Solver
saveSolution actions initial = go (selected initial) (length actions) actions initial
  where
    go board !remaining suffix !s =
      let saved = saveProof board remaining suffix s in case suffix of
        [] | won (definition s) board -> saved
           | otherwise -> error "Beam solver returned a non-winning path"
        action : rest -> case applyAction (definition s) board action of
          Right next -> go next (remaining - 1) rest saved
          Left _ -> error "Beam solver returned an invalid action"

saveProof :: Board -> Int -> [Action] -> Solver -> Solver
saveProof board remaining actions s = case Map.lookup board (proofs s) of
  Just (Proof best _ _) | best <= remaining -> s
  old -> trimProofs s {clock = clock s + 1,
    proofs = Map.insert board (Proof remaining (clock s) actions) (proofs s),
    proofOrder = Map.insert (clock s) board (case old of
      Just (Proof _ stamp _) -> Map.delete stamp (proofOrder s)
      Nothing -> proofOrder s)}

trimProofs :: Solver -> Solver
trimProofs s
  | Map.size (proofs s) <= 4096 = s
  | otherwise = case Map.minViewWithKey (proofOrder s) of
      Nothing -> s
      Just ((_, board), rest) -> trimProofs s
        {proofs = Map.delete board (proofs s), proofOrder = rest}
