{-# LANGUAGE BangPatterns #-}
-- | Cold-search alternatives for controlled solver experiments.
module Solitaire.Solver.Strategies
  ( Algorithm(..), algorithms, algorithmName, parseAlgorithm
  , SearchConfig(..), defaultSearchConfig
  , StopReason(..), SearchReport(..), searchWith
  ) where

import qualified Data.List as List
import qualified Data.Map.Strict as Map
import qualified Data.Sequence as Seq
import Solitaire.Engine
import qualified Solitaire.Solver.Internal as I

data Algorithm = Current | BreadthFirst | Greedy | WeightedAStar | BoundedBestFirst
  deriving (Eq, Ord, Enum, Bounded, Show)

algorithms :: [Algorithm]
algorithms = [minBound .. maxBound]

algorithmName :: Algorithm -> String
algorithmName Current = "current"
algorithmName BreadthFirst = "bfs"
algorithmName Greedy = "greedy"
algorithmName WeightedAStar = "weighted-astar"
algorithmName BoundedBestFirst = "bounded-best-first"

parseAlgorithm :: String -> Maybe Algorithm
parseAlgorithm name = lookup name [(algorithmName a, a) | a <- algorithms]

data SearchConfig = SearchConfig
  { expansionBudget :: !Int
  , frontierWidth :: !Int
  , visitedCapacity :: !Int
  } deriving (Eq, Show)

defaultSearchConfig :: SearchConfig
defaultSearchConfig = SearchConfig 10000 256 4096

data StopReason = Victory | Exhaustive | ExpansionLimit | Pruned
  deriving (Eq, Show)

data SearchReport = SearchReport
  { stopReason :: !StopReason
  , winningActions :: Maybe [Action]
  , expansions :: !Int
  , shorteningExpansions :: !Int
  , generatedTransitions :: !Int
  , peakFrontier :: !Int
  , peakVisited :: !Int
  , discardedNodes :: !Int
  } deriving (Eq, Show)

-- The existing solver is advanced in one-expansion slices to collect real
-- frontier/visited high-water marks, without changing its deterministic order.
searchWith :: Algorithm -> SearchConfig -> Definition -> Board -> SearchReport
searchWith Current config def initial = current 0 0 0 0 start
  where
    start = I.newSolver (I.SolverLimits maxBound maxBound) def initial
    current !spent !pf !pv !gt solver =
      let active = I.searches solver Map.! initial
          pf' = max pf (Map.size (I.frontier active))
          pv' = max pv (Map.size (I.seen active))
          edges = I.cacheEntries solver - Map.size (I.cache solver)
          -- Each cached edge is generated once: no eviction in a cold run.
          gt' = max gt edges
          finish why candidate = SearchReport why candidate (I.expanded active)
            (I.shorteningExpanded active) gt' pf' pv' 0
      in case I.outcome active of
        Just (I.Solved actions) -> finish Victory (Just actions)
        Just I.Exhausted -> finish Exhaustive Nothing
        _ | spent >= max 0 (expansionBudget config) ->
          -- Match one-shot solve: retain a candidate if shortening is unfinished.
          case I.shortening active of
            Just phase -> finish Victory (Just (I.solution phase))
            Nothing -> case I.advance 0 solver of
              (I.Finished (I.Solved actions) _, _) -> finish Victory (Just actions)
              (I.Finished I.Exhausted _, _) -> finish Exhaustive Nothing
              _ -> finish ExpansionLimit Nothing
        _ -> let (_, next) = I.advance 1 solver
                 activeNext = I.searches next Map.! initial
             in current (spent + I.expanded activeNext - I.expanded active)
                  pf' pv' gt' next
searchWith algorithm config def initial = go 0 1 0 1 1 0 initialSeen initialOrder initialQueue
  where
    key = I.searchKey (I.newSolver (I.SolverLimits 1 2) def initial)
    initialKey = key initial
    initialSeen = Map.singleton initialKey (0 :: Int, 0 :: Int)
    initialOrder = Seq.singleton (initialKey, 0 :: Int)
    initialQueue = Map.singleton (priority algorithm def initial 0, 0 :: Int) (initial, [], 0 :: Int)
    bounded = algorithm == BoundedBestFirst
    width = max 1 (frontierWidth config)
    capacity = max 1 (visitedCapacity config)
    -- The bounded variant evicts visited keys FIFO. It may revisit a state,
    -- so any prior pruning prevents an exhaustion proof.
    go !expanded !serial !generated !pf !pv !pruned visited order queue =
      case Map.minViewWithKey queue of
        Nothing -> report (if pruned > 0 then Pruned else Exhaustive) Nothing
        Just ((_, (board, path, depth)), rest)
          | Just (best, _) <- Map.lookup (key board) visited, depth > best ->
              go expanded serial generated pf pv pruned visited order rest
          | won def board -> report Victory (Just (reverse path))
          | expanded >= max 0 (expansionBudget config) -> report ExpansionLimit Nothing
          | otherwise ->
              let edges = legalTransitions def board
                  (s, v, o, q, dropped) = List.foldl' (enqueue (depth + 1) path)
                    (serial, visited, order, rest, 0) edges
              in go (expanded + 1) s (generated + length edges)
                   (max pf (Map.size q)) (max pv (Map.size v)) (pruned + dropped) v o q
      where
        report why candidate = SearchReport why candidate expanded 0 generated pf pv pruned

    enqueue depth path state@(serial, visited, order, queue, dropped) (action, board)
      | Just (best, _) <- Map.lookup k visited, best <= depth = state
      | otherwise =
          let visited' = Map.insert k (depth, serial) visited
              -- Unbounded searches need no eviction history.
              order' = if bounded then order Seq.|> (k, serial) else order
              (v, o, evicted) = if bounded then trimSeen visited' order' else (visited', order', 0)
              ready = Map.insert (priority algorithm def board depth, serial) (board, action : path, depth) queue
              (q, removed) = if bounded && Map.size ready > width
                then (Map.deleteMax ready, 1) else (ready, 0)
          in (serial + 1, v, o, q, dropped + evicted + removed)
      where k = key board

    trimSeen visited order
      | Map.size visited <= capacity && Seq.length order <= capacity = (visited, order, 0)
      | otherwise = case Seq.viewl order of
          Seq.EmptyL -> (visited, order, 0)
          (k, stamp) Seq.:< rest ->
            let current = maybe False ((== stamp) . snd) (Map.lookup k visited)
                next = if current then Map.delete k visited else visited
                (v, o, n) = trimSeen next rest
            in (v, o, n + fromEnum current)

-- BFS uses unit action costs, including Draw and multi-card Move. The other
-- policies are deliberately inadmissible and make no optimality claim.
priority :: Algorithm -> Definition -> Board -> Int -> (Int, Int, Int, Int)
priority BreadthFirst _ _ depth = (depth, 0, 0, 0)
priority Greedy def board depth =
  let (progress, hidden, vacant) = features def board
  in (-progress, hidden, -vacant, depth)
priority algorithm def board depth =
  let (progress, hidden, vacant) = features def board
      remaining = 13 * length (deckSuits def) - progress
      columns = [entries | (Pile Tableau _, entries) <- Map.toList board]
      needed suit' = 1 + maximum (0 : [fromEnum (rank card) + 1
        | (Pile Foundation _, Entry _ card : _) <- Map.toList board, suit card == suit'])
      blockers = sum [i | entries <- columns, (i, Entry _ card) <- zip [0 ..] entries,
        fromEnum (rank card) + 1 == needed (suit card)]
      -- Exposed same-suit descending segments matter for Spider's collection.
      breaks = sum [length [() | (Entry Up a, Entry Up b) <- zip entries (drop 1 entries),
        suit a /= suit b || fromEnum (rank a) + 1 /= fromEnum (rank b)] | entries <- columns]
      cells = sum [length entries | (Pile Cell _, entries) <- Map.toList board]
      spiderLike = any isCollection (automatic def)
      h = 6 * remaining + 4 * hidden +
        (if spiderLike then 3 * breaks else 2 * blockers + 3 * cells) - vacant
      cost = if algorithm == WeightedAStar then depth + 3 * h else h
  in (cost, hidden, -vacant, depth)
  where
    isCollection (CollectRun _ _ _ _ _) = True
    isCollection _ = False

features :: Definition -> Board -> (Int, Int, Int)
features def board = (goalProgress def board,
  sum [length [() | Entry Down _ <- entries]
      | (Pile group _, entries) <- Map.toList board, group /= Stock],
  length [() | (Pile group _, entries) <- Map.toList board,
    group `elem` [Tableau, Cell], null entries])
