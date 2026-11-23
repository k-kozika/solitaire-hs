{-# LANGUAGE BangPatterns #-}
-- | Incomplete, Spider-specific beam search. Every returned move uses the
-- registered four-suit rules; greedy closure and beam pruning sacrifice
-- completeness and shortest-path guarantees.
module Solitaire.Solver.Spider
  ( SpiderLimits(..), defaultSpiderLimits, SpiderStop(..), SpiderResult(..)
  , searchSpider
  ) where

import Data.Bits (xor)
import qualified Data.ByteString as Bytes
import qualified Data.List as List
import qualified Data.Map.Strict as Map
import qualified Data.Set as Set
import Data.Word (Word64, Word8)
import Solitaire.Engine
import Solitaire.Games.Spider (spider)

data SpiderLimits = SpiderLimits
  { spiderWorkLimit :: !Int, spiderBeamWidth :: !Int, spiderDepthLimit :: !Int }
  deriving (Eq, Show)

defaultSpiderLimits :: SpiderLimits
defaultSpiderLimits = SpiderLimits 500000 64 500

data SpiderStop = SpiderSolved | SpiderWorkLimit | SpiderPruned
  deriving (Eq, Show)

data SpiderResult = SpiderResult
  { spiderStop :: !SpiderStop, spiderActions :: Maybe [Action]
  , spiderBranchExpansions :: !Int, spiderClosureScans :: !Int
  , spiderClosureMoves :: !Int, spiderGenerated :: !Int
  , spiderPeakFrontier :: !Int, spiderPeakVisited :: !Int
  , spiderBestCollected :: !Int
  } deriving (Eq, Show)

data Node = Node !Int !Word64 !Bytes.ByteString !Int !Int !Board ![Action]
data Counts = Counts !Int !Int !Int !Int !Int !Int !Int

columns :: [Pile]
columns = [Pile Tableau n | n <- [1 .. 10]]

-- Same-suit maximal runs can be moved together later, so greedily join them.
-- This is a heuristic commitment, especially before a deal: it is not an
-- exhaustion proof or a claim that all winning lines are preserved.
-- A scan spends one unit even if there is no join. Each successful scan either
-- reveals a hidden card, collects a run, or reduces the number of suited runs.
closeRuns :: Int -> Board -> [Action] -> (Board, [Action], Int, Int, Bool)
closeRuns allowance = go (max 0 allowance) 0 0
  where
    go remaining !scans !moves board path
      | won spider board = (board, path, scans, moves, True)
      | remaining == 0 = (board, path, scans, moves, False)
      | otherwise = case List.sortOn (\(priority, _, _) -> negate priority) (joins board) of
          [] -> (board, path, scans + 1, moves, True)
          (_, action, next) : _ -> go (remaining - 1) (scans + 1) (moves + 1) next (action : path)

    joins board =
      [(count + 100 * fromEnum (covered rest), action, next)
      | source <- columns, let entries = pileCards board source
      , let (chunk, rest) = suitedPrefix entries
      , Entry _ bottom : _ <- [reverse chunk]
      , let count = length chunk
      , target <- columns, source /= target
      , Entry Up parent : _ <- [pileCards board target]
      , suit bottom == suit parent, fromEnum (rank bottom) + 1 == fromEnum (rank parent)
      , let action = Move count source target
      , Right next <- [applyAction spider board action]]
    covered (Entry Down _ : _) = True
    covered _ = False

suitedPrefix :: [Entry] -> ([Entry], [Entry])
suitedPrefix (entry@(Entry Up card) : rest) =
  let (prefix, suffix) = more card rest in (entry : prefix, suffix)
  where
    more previous (next@(Entry Up current) : remaining)
      | suit previous == suit current && fromEnum (rank previous) + 1 == fromEnum (rank current) =
          let (prefix, suffix) = more current remaining in (next : prefix, suffix)
    more _ remaining = ([], remaining)
suitedPrefix entries = ([], entries)

node :: Board -> [Action] -> Node
node board path = Node score tie key phase collected board path
  where
    phase = length (pileCards board (Pile Stock 1)) `div` 10
    piles = map (pileCards board) columns
    encoded = map (map encode) piles
    -- Deal destinations remain distinct until the stock is empty. Foundations
    -- never supply moves in Spider; their count follows from the remaining cards.
    ordered = if phase == 0 then List.sort encoded else encoded
    key = Bytes.pack (fromIntegral phase : concatMap (0 :) ordered)
    tie = Bytes.foldl' (\h x -> (h `xor` fromIntegral x) * 1099511628211) 2 key
    collected = goalProgress spider board
    hidden = sum [length [() | Entry Down _ <- entries] | entries <- piles]
    vacant = length (filter null piles)
    adjacent sameSuit = sum
      [length [() | (Entry Up a, Entry Up b) <- zip entries (drop 1 entries)
        , fromEnum (rank a) + 1 == fromEnum (rank b), not sameSuit || suit a == suit b]
      | entries <- piles]
    score = 1000 * collected - 80 * hidden + 250 * vacant + 80 * adjacent True + 3 * adjacent False
    encode (Entry face (Card r s)) = fromIntegral
      (1 + fromEnum r * 4 + fromEnum s + if face == Down then 52 else 0) :: Word8

-- Work counts both full legalTransitions enumerations and greedy closure scans.
-- It is stricter than counting only beam-node expansions. Depth counts beam
-- layers, while returned action counts include every committed closure move.
searchSpider :: SpiderLimits -> Board -> SpiderResult
searchSpider limits initial =
  let (board, path, scans, moves, closed) = closeRuns budget initial []
      root@(Node _ _ key _ collected _ _) = node board path
      counts = Counts 0 scans moves 0 1 1 collected
  in if won spider board then finish SpiderSolved (Just (reverse path)) counts
     else if not closed then finish SpiderWorkLimit Nothing counts
     else layers 0 counts (Set.singleton key) [root]
  where
    budget = max 0 (spiderWorkLimit limits)
    width = max 1 (spiderBeamWidth limits)
    depthLimit = max 0 (spiderDepthLimit limits)
    spent (Counts branches scans _ _ _ _ _) = branches + scans
    finish why actions (Counts branches scans moves generated pf pv progress) =
      SpiderResult why actions branches scans moves generated pf pv progress

    layers !depth !counts !seen ready
      | spent counts >= budget = finish SpiderWorkLimit Nothing counts
      | null ready || depth >= depthLimit = finish SpiderPruned Nothing counts
      | otherwise = expandLayer depth counts seen ready Map.empty

    expandLayer depth counts seen [] candidates =
      let grouped = Map.fromListWith (++)
            [(phase, [candidate]) | candidate@(Node _ _ _ phase _ _ _) <- Map.elems candidates]
          priority (Node score tie _ _ _ _ _) = (negate score, tie)
          next = concatMap (take width . List.sortOn priority) (Map.elems grouped)
          seen' = List.foldl' (\s (Node _ _ key _ _ _ _) -> Set.insert key s) seen next
          Counts branches scans moves generated pf pv progress = counts
          updated = Counts branches scans moves generated (max pf (length next))
            (max pv (Set.size seen')) progress
      in layers (depth + 1) updated seen' next
    expandLayer depth counts seen (Node _ _ _ _ _ board path : rest) candidates
      | spent counts >= budget = finish SpiderWorkLimit Nothing counts
      | otherwise =
          let edges = legalTransitions spider board
              Counts branches scans moves generated pf pv progress = counts
              updated = Counts (branches + 1) scans moves (generated + length edges) pf pv progress
          in successors depth updated seen rest candidates path edges

    successors depth counts seen rest candidates _ [] =
      expandLayer depth counts seen rest candidates
    successors depth counts seen rest candidates path ((action, raw) : edges) =
      let (board, actions, addedScans, addedMoves, closed) =
            closeRuns (budget - spent counts) raw (action : path)
          candidate@(Node _ _ key _ collected _ _) = node board actions
          Counts branches scans moves generated pf pv progress = counts
          updated = Counts branches (scans + addedScans) (moves + addedMoves)
            generated pf pv (max progress collected)
      in if won spider board then finish SpiderSolved (Just (reverse actions)) updated
         else if not closed then finish SpiderWorkLimit Nothing updated
         else let pending = if Set.member key seen then candidates
                            else Map.insertWith (\_ old -> old) key candidate candidates
              in successors depth updated seen rest pending path edges
