module Solitaire.Solver.Internal where

import qualified Data.List as List
import qualified Data.Map.Strict as Map
import qualified Data.Ord as Ord
import qualified Data.Set as Set
import qualified Data.Sequence as Seq
import Solitaire.Engine

data SearchResult = Solved [Action] | Exhausted | LimitReached
  deriving (Eq, Show)

-- Counts are cumulative expansions of the selected starting board.
-- Finished never contains LimitReached: running out of budget is inconclusive.
data SearchProgress = Searching Int | Finished SearchResult Int | RetentionLimit Int
  deriving (Eq, Show)

data SolverLimits = SolverLimits { maxSearches :: Int, maxEntries :: Int }
  deriving (Eq, Show)

defaultSolverLimits :: SolverLimits
defaultSolverLimits = SolverLimits 8 100000

-- Only the search identity is normalized; paths always name actual piles.
newtype SearchKey = SearchKey Board deriving (Eq, Ord)
type Score = (Ord.Down Int, Int, Ord.Down Int)
type Frontier = Map.Map (Score, Int, Integer) (Board, [Action])
data Search = Search
  { searchPlan :: TransitionPlan
  , seen :: !(Map.Map SearchKey (Int, Board)), frontier :: !Frontier, ticket :: !Integer
  , expanded :: !Int, searchAge :: !Integer, outcome :: Maybe SearchResult
  , shortening :: Maybe Shortening, shorteningExpanded :: !Int
  }
data Shortening = Shortening
  { solution :: [Action], positions :: [Board], startPosition :: !Int
  , targets :: !(Map.Map SearchKey (Int, Board)), bridge :: Maybe Bridge
  , startExpanded :: !Int
  }
data Bridge = Bridge
  { bridgeQueue :: !(Seq.Seq (Board, [Action], Int))
  , bridgeSeen :: !(Set.Set SearchKey)
  }
data Cached = Cached
  { cachedScore :: Maybe Score, transitions :: Maybe [(Action, Board)]
  , proven :: Maybe SearchResult, cacheAge :: !Integer
  }
-- The definition and all internals stay private. No visited map crosses roots.
data Solver = Solver
  { definition :: Definition, symmetricGroups :: [Group]
  , limits :: SolverLimits, selected :: Board
  , searches :: !(Map.Map Board Search), cache :: !(Map.Map Board Cached)
  , cacheOrder :: !(Map.Map Integer Board), cacheEntries :: !Int
  , clock :: !Integer, generated :: !Int
  }

data SolverStats = SolverStats
  { retainedSearches :: Int, retainedEntries :: Int, transitionGenerations :: Int
  , shorteningExpansions :: Int }
  deriving (Eq, Show)

solverStats :: Solver -> SolverStats
solverStats s = SolverStats (Map.size (searches s)) (entryCount s) (generated s)
  (shorteningExpanded (searches s Map.! selected s))

-- Exact selectors and order-sensitive stock/automatic rules disable the entire
-- affected group. Initial dealing/fixed cards do not constrain later moves.
interchangeable :: Definition -> [Group]
interchangeable def = filter (`notElem` distinguished) [Tableau, Cell, Foundation]
  where
    groupOf (Pile group _) = group
    exact (ExactPile pile) = [groupOf pile]
    exact (GroupPiles _) = []
    distinguished = concat
      [exact from ++ exact to | Transfer from to _ _ <- transfers def]
      ++ case stockRule def of
        NoStock -> automaticGroups
        DrawTo from to _ _ -> map groupOf [from, to] ++ automaticGroups
        DealAcross from to _ -> groupOf from : to : automaticGroups
    automaticGroups = concat
      [[from, to] | CollectRun from to _ _ _ <- automatic def]

searchKey :: Solver -> Board -> SearchKey
searchKey s board = {-# SCC "searchKey" #-} SearchKey (List.foldl' normalize board (symmetricGroups s))
  where
    normalize current group = List.foldl' (\acc (pile, entries) -> Map.insert pile entries acc)
      current (zip (pilesIn group board) (List.sort [pileCards board p | p <- pilesIn group board]))

-- Map pile names in a suffix from an equivalent old board onto an actual one.
-- Sorting (contents, pile) pairs makes even multiple empty piles deterministic.
renameSuffix :: Solver -> Board -> Board -> [Action] -> Maybe [Action]
renameSuffix s old actual actions
  | searchKey s old /= searchKey s actual = Nothing
  | otherwise = Just (map rename actions)
  where
    ordered board group = List.sortOn (\p -> (pileCards board p, p)) (pilesIn group board)
    permutation = Map.fromList (concat
      [zip (ordered old group) (ordered actual group) | group <- symmetricGroups s])
    pile p = Map.findWithDefault p p permutation
    rename Draw = Draw
    rename (Move n from to) = Move n (pile from) (pile to)

newSolver :: SolverLimits -> Definition -> Board -> Solver
newSolver lim def board = selectBoard board
  (Solver def (interchangeable def) lim board Map.empty Map.empty Map.empty 0 0 0)

selectBoard :: Board -> Solver -> Solver
selectBoard board s = case Map.lookup board (searches s) of
  Just _ -> trim s {selected = board}
  Nothing ->
    let (priority, prepared) = cachedPriority board s
        search = Search (compileTransitions (definition s) board) (Map.singleton (searchKey s board) (0, board))
          (Map.singleton (priority, 0, 0) (board, []))
          1 0 (clock s) Nothing Nothing 0
    in trim prepared {selected = board, clock = clock prepared + 1,
         searches = Map.insert board search (searches prepared)}

putSearch :: Search -> Solver -> Solver
putSearch search s = s {searches = Map.insert (selected s) search (searches s)}

complete :: SearchResult -> Solver -> (SearchProgress, Solver)
complete result s =
  let search = searches s Map.! selected s
      saved = saveProof (selected s) search result s
      finished = search {outcome = Just result, shortening = Nothing}
      done = case result of
        Solved _ -> finished {seen = Map.empty, frontier = Map.empty}
        _ -> finished
  in (Finished result (expanded search), trim (putSearch done saved))

-- One expansion is a transaction. If its mandatory state cannot fit, keep
-- the previous frontier and visited map intact so it can never falsely exhaust.
-- Shortening spends the same expansion budget, and can pause at every BFS node.
advance :: Int -> Solver -> (SearchProgress, Solver)
advance budget = {-# SCC "advance" #-} go (max 0 budget)
  where
    go remaining s =
      let root = selected s
          search = searches s Map.! root
          known = Map.lookup root (cache s) >>= proven
      in case outcome search of
        Just result -> case (result, known) of
          (Solved old, Just (Solved better)) | length better < length old ->
            complete (Solved better) s
          _ -> (Finished result (expanded search), s)
        Nothing | Just (Solved actions) <- known ->
          let best = case shortening search of
                Just sh | length (solution sh) < length actions -> solution sh
                _ -> actions
          in finishSolution best s
        Nothing | Just Exhausted <- known -> complete Exhausted s
        Nothing -> case shortening search of
          Just sh -> shorten remaining s search sh
          Nothing -> case Map.minViewWithKey (frontier search) of
            Nothing -> complete Exhausted s
            Just (((_, depth, _), (board, path)), queue)
              -- A shorter path may have replaced this queued representative.
              | Just (best, _) <- Map.lookup (searchKey s board) (seen search)
              , depth > best -> go remaining (putSearch search {frontier = queue} s)
              | won (definition s) board -> begin remaining (reverse path) s
              | Just (Solved rest) <- Map.lookup board (cache s) >>= proven ->
                  begin remaining (reverse path ++ rest) s
              | Just Exhausted <- Map.lookup board (cache s) >>= proven ->
                  go remaining (putSearch search {frontier = queue} s)
              | remaining == 0 -> (Searching (expanded search), s)
              | otherwise ->
                  let (edges, prepared) = cachedTransitions board s
                      (nextTicket, visited, ready, scored) = List.foldl'
                        (enqueue (depth + 1) path)
                        (ticket search, seen search, queue, prepared) edges
                      next = search {seen = visited, frontier = ready,
                        ticket = nextTicket, expanded = expanded search + 1}
                      candidate = trim (putSearch next scored)
                  in if entryCount candidate > max 0 (maxEntries (limits s))
                     then (RetentionLimit (expanded search), trim s
                       {searches = Map.restrictKeys (searches s) (Map.keysSet (searches candidate)),
                        cache = Map.empty, cacheOrder = Map.empty, cacheEntries = 0})
                     else go (remaining - 1) candidate

    enqueue depth path state@(serial, visited, queue, s) (action, board)
      | Just (best, _) <- Map.lookup key visited, best <= depth = state
      | otherwise =
          let (priority, next) = cachedPriority board s
          in (serial + 1, Map.insert key (depth, board) visited,
              Map.insert (priority, depth, serial) (board, action : path) queue, next)
      where key = searchKey s board

    begin remaining actions s = case checkedSolution s actions of
      Nothing -> error "Solver produced an invalid winning path"
      Just boards ->
        let (shorter, replayed) = eraseLoops s actions boards
            sh = Shortening shorter replayed 0 (targetIndex s replayed) Nothing 0
            search = searches s Map.! selected s
            next = trim (putSearch search
              {seen = Map.empty, frontier = Map.empty, shortening = Just sh} s)
        in if entryCount next > max 0 (maxEntries (limits s))
           then finishSolution shorter next
           else go remaining next

    shorten remaining s search sh
      | shorteningExpanded search >= 512 || startPosition sh >= length (solution sh) - 1 =
          finishSolution (solution sh) s
      | otherwise =
          let i = startPosition sh
              board = positions sh !! i
              initial = Bridge (Seq.singleton (board, [], 0))
                (Set.singleton (searchKey s board))
              bfs = maybe initial id (bridge sh)
          in case Seq.viewl (bridgeQueue bfs) of
            Seq.EmptyL -> nextStart remaining s search sh
            _ | startExpanded sh >= 16 -> nextStart remaining s search sh
            (current, path, depth) Seq.:< queue
              | remaining == 0 -> (Searching (expanded search), s)
              | otherwise ->
                  let (edges, prepared) = cachedTransitions current s
                      replacement = firstJust [do
                        (j, target) <- Map.lookup (searchKey s next) (targets sh)
                        if j <= i + depth + 1 then Nothing else do
                          suffix <- renameSuffix s target next (drop j (solution sh))
                          let actions = take i (solution sh) ++ reverse (action : path) ++ suffix
                          boards <- checkedSolution s actions
                          let (shorter, replayed) = eraseLoops s actions boards
                          pure (Shortening shorter replayed i (targetIndex s replayed) Nothing
                            (startExpanded sh + 1))
                        | (action, next) <- edges]
                      step (visitedSoFar, pending) (action, next)
                        | depth + 1 >= min 4 (length (solution sh) - i - 1)
                          || Set.member key visitedSoFar = (visitedSoFar, pending)
                        | otherwise = (Set.insert key visitedSoFar,
                            pending Seq.|> (next, action : path, depth + 1))
                        where key = searchKey s next
                      (visited, ready) = List.foldl' step (bridgeSeen bfs, queue) edges
                      continued = sh {bridge = Just (Bridge ready visited),
                        startExpanded = startExpanded sh + 1}
                      chosen = maybe continued id replacement
                      nextSearch = search {shortening = Just chosen,
                        expanded = expanded search + 1,
                        shorteningExpanded = shorteningExpanded search + 1}
                      candidate = trim (putSearch nextSearch prepared)
                  in if entryCount candidate > max 0 (maxEntries (limits s))
                     -- The expansion is rolled back; a valid incumbent already exists.
                     then finishSolution (solution sh) s
                     else go (remaining - 1) candidate

    nextStart remaining s search sh = go remaining (putSearch search
      {shortening = Just sh {startPosition = startPosition sh + 1, bridge = Nothing, startExpanded = 0}} s)

-- Every adopted replacement and every returned incumbent is replayed in full.
checkedSolution :: Solver -> [Action] -> Maybe [Board]
checkedSolution s actions = case replay (selected s) actions of
  Right boards | won (definition s) (last boards) -> Just boards
  _ -> Nothing
  where
    replay board [] = Right [board]
    replay board (action : rest) = do
      next <- applyAction (definition s) board action
      (board :) <$> replay next rest

finishSolution :: [Action] -> Solver -> (SearchProgress, Solver)
finishSolution actions s = case checkedSolution s actions of
  Just _ -> complete (Solved actions) s
  Nothing -> error "Solver produced an invalid winning path"

targetIndex :: Solver -> [Board] -> Map.Map SearchKey (Int, Board)
targetIndex s boards = Map.fromList [(searchKey s b, (i, b)) | (i, b) <- zip [0 ..] boards]

firstJust :: [Maybe a] -> Maybe a
firstJust [] = Nothing
firstJust (Just x : _) = Just x
firstJust (Nothing : rest) = firstJust rest

-- Erase a repeated search identity, then rename the suffix onto the earlier
-- arrangement. Full replay also checks automatic effects after the permutation.
eraseLoops :: Solver -> [Action] -> [Board] -> ([Action], [Board])
eraseLoops s actions boards = case findLoop Map.empty (zip [0 ..] boards) of
  Nothing -> (actions, boards)
  Just (i, earlier, j, later) -> case do
    suffix <- renameSuffix s later earlier (drop j actions)
    let shorter = take i actions ++ suffix
    replayed <- checkedSolution s shorter
    pure (shorter, replayed) of
      Just (shorter, replayed) -> eraseLoops s shorter replayed
      Nothing -> (actions, boards)
  where
    findLoop _ [] = Nothing
    findLoop visited ((j, board) : rest) =
      let key = searchKey s board
      in case Map.lookup key visited of
        Just (i, earlier) -> Just (i, earlier, j, board)
        Nothing -> findLoop (Map.insert key (j, board) visited) rest

cachedPriority :: Board -> Solver -> (Score, Solver)
cachedPriority board s = {-# SCC "cachedPriority" #-} case Map.lookup board (cache s) >>= cachedScore of
  Just value -> (value, s)
  Nothing -> let value = score (definition s) board
             in (value, updateCache board (\c -> c {cachedScore = Just value}) s)

cachedTransitions :: Board -> Solver -> ([(Action, Board)], Solver)
cachedTransitions board s = {-# SCC "cachedTransitions" #-} case Map.lookup board (cache s) >>= transitions of
  Just edges -> (edges, s)
  Nothing -> let edges = plannedTransitions (searchPlan (searches s Map.! selected s)) board
             in (edges, updateCache board (\c -> c {transitions = Just edges})
                  s {generated = generated s + 1})

cacheCost :: Cached -> Int
cacheCost c = 1 + maybe 0 length (transitions c)

updateCache :: Board -> (Cached -> Cached) -> Solver -> Solver
updateCache board update s =
  {-# SCC "updateCache" #-}
  let old = Map.lookup board (cache s)
      value = update (maybe (Cached Nothing Nothing Nothing (clock s)) id old)
  in s {cache = Map.insert board value (cache s), clock = clock s + 1,
        cacheOrder = Map.insert (cacheAge value) board (cacheOrder s),
        cacheEntries = cacheEntries s + cacheCost value - maybe 0 cacheCost old}

saveProof :: Board -> Search -> SearchResult -> Solver -> Solver
saveProof root search result s = case result of
  Solved actions -> suffixes root actions s
  -- Every enqueued board was expanded or already proven exhausted.
  -- Cycles alone and budget/retention stops never register negative results.
  Exhausted -> Map.foldl' (\acc (_, board) -> record board Exhausted acc)
    (record root Exhausted s) (seen search)
  LimitReached -> s
  where
    record board value = updateCache board (\c -> c {proven = keep (proven c) value})
    keep (Just (Solved old)) (Solved new) | length old <= length new = Just (Solved old)
    keep (Just old@(Solved _)) Exhausted = Just old
    keep _ value = Just value
    suffixes board actions acc =
      let saved = record board (Solved actions) acc
      in case actions of
        [] -> saved
        action : rest -> case applyAction (definition s) board action of
          Right next -> suffixes next rest saved
          Left _ -> saved -- Only engine-produced paths enter this function.

entryCount :: Solver -> Int
entryCount s = {-# SCC "entryCount" #-} cacheEntries s + Map.foldl' (\n x ->
  n + Map.size (seen x) + Map.size (frontier x) + maybe 0 shortCost (shortening x)) 0 (searches s)

shortCost :: Shortening -> Int
shortCost sh = Map.size (targets sh) + maybe 0
  (\bfs -> Set.size (bridgeSeen bfs) + Seq.length (bridgeQueue bfs)) (bridge sh)

-- Evict whole inactive searches first, then cache keys in insertion order.
-- An active search is never partially deleted, even with a limit below its size.
trim :: Solver -> Solver
trim s = {-# SCC "trim" #-} trimInternal s

trimInternal :: Solver -> Solver
trimInternal s
  | tooMany || tooBig = case oldestInactive of
      Just board -> trim s {searches = Map.delete board (searches s)}
      Nothing | tooBig -> case Map.minViewWithKey (cacheOrder s) of
        Just ((_, board), rest) ->
          let cost = maybe 0 cacheCost (Map.lookup board (cache s))
          in trim s {cache = Map.delete board (cache s), cacheOrder = rest,
                     cacheEntries = cacheEntries s - cost}
        Nothing -> s
      Nothing -> s
  | otherwise = s
  where
    tooMany = Map.size (searches s) > max 1 (maxSearches (limits s))
    tooBig = entryCount s > max 0 (maxEntries (limits s))
    oldestInactive = case List.sortOn (searchAge . snd)
      (Map.toList (Map.delete (selected s) (searches s))) of
        (board, _) : _ -> Just board
        [] -> Nothing

-- The one-shot API uses the same steps with no retention restriction.
solve :: Int -> Definition -> Board -> SearchResult
solve budget def board =
  let (progress, s) = advance budget (newSolver (SolverLimits maxBound maxBound) def board)
  in case progress of
    Finished result _ -> result
    _ -> case shortening (searches s Map.! board) of
      Just sh | Just _ <- checkedSolution s (solution sh) -> Solved (solution sh)
      _ -> LimitReached

data BoardCounts = BoardCounts !Int !Int

score :: Definition -> Board -> Score
score def board =
  let BoardCounts hidden empty = Map.foldlWithKey' count (BoardCounts 0 0) board
  in (Ord.Down (goalProgress def board), hidden, Ord.Down empty)
  where
    count (BoardCounts hidden empty) (Pile group _) entries = BoardCounts
      (hidden + if group == Stock then 0 else length [() | Entry Down _ <- entries])
      (empty + if group `elem` [Cell, Tableau] && null entries then 1 else 0)
