module StrategySpec (tests) where

import Control.Monad (foldM, forM_, unless)
import qualified Data.Map.Strict as Map
import Solitaire.Engine
import Solitaire.Games (klondike)
import Solitaire.Solver (SearchResult(..), solve)
import Solitaire.Solver.Strategies
import System.Exit (die)

tests :: IO ()
tests = do
  let t = Pile Tableau
      f = Pile Foundation
      up r s = Entry Up (Card r s)
      def = klondike {goal = Clear Tableau, stockRule = NoStock}
      board = Map.fromList [(t 1, [up Ace Spades, up Two Spades]), (t 2, []), (f 1, [])]
      config = SearchConfig 1000 16 32
  forM_ algorithms $ \algorithm -> do
    let result = searchWith algorithm config def board
    actions <- maybe (die ("Missing strategy solution: " ++ show algorithm)) pure (winningActions result)
    final <- either die pure (foldM (applyAction def) board actions)
    check "All strategies replay to victory" (won def final && expansions result <= 1000)
    check "Unit action BFS finds the known two-action optimum" (algorithm /= BreadthFirst || length actions == 2)
    check "Nonwinning zero budgets remain inconclusive" $
      stopReason (searchWith algorithm (config {expansionBudget = 0}) def board) == ExpansionLimit
    check "Already won roots require no expansion" $
      winningActions (searchWith algorithm (config {expansionBudget = 0}) def final) == Just []
    check "Winning successors are checked after the last permitted expansion" $
      fmap length (winningActions (searchWith algorithm (config {expansionBudget = 2}) def board)) == Just 2
  -- A two-board stock cycle is exhaustively closed by unbounded searches.
  let cycleDef = klondike {transfers = []}
      cycleBoard = Map.fromList [(Pile Stock 1, [Entry Down (Card Ace Spades)]), (Pile Waste 1, [])]
  forM_ algorithms $ \algorithm -> do
    let result = searchWith algorithm config cycleDef cycleBoard
    check "Finite cycles exhaust when nothing was pruned" (stopReason result == Exhaustive)
  let small = searchWith BoundedBestFirst (SearchConfig 25 1 1) cycleDef cycleBoard
  check "Visited eviction never produces a false exhaustion proof" $
    discardedNodes small > 0 && stopReason small /= Exhaustive &&
    peakVisited small <= 1 && peakFrontier small <= 1 && expansions small <= 25
  let deadEndDef = def {transfers =
        [Transfer (GroupPiles Tableau) (GroupPiles Cell) Single EmptyOnly]}
      deadEndBoard = Map.fromList
        [(t 1, [up Ace Spades]), (t 2, [up Two Hearts]), (Pile Cell 1, [])]
      pruned = searchWith BoundedBestFirst (SearchConfig 100 1 32) deadEndDef deadEndBoard
  check "Dropping frontier nodes reports Pruned when retained dead ends run out" $
    stopReason pruned == Pruned && discardedNodes pruned == 1 && peakFrontier pruned == 1 &&
    stopReason (searchWith BreadthFirst config deadEndDef deadEndBoard) == Exhaustive
  initial <- either die pure (newGame klondike 7)
  let baseline = searchWith Current (config {expansionBudget = 3500}) klondike initial
  check "Instrumenting the current solver preserves its exact candidate" $
    fmap Solved (winningActions baseline) == Just (solve 3500 klondike initial)

check :: String -> Bool -> IO ()
check label ok = unless ok (die ("FAILED: " ++ label))
