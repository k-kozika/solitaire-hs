module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (foldM, unless)
import Data.List (intercalate)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Stats
import Solitaire.Engine
import Solitaire.Games (games)
import Solitaire.Solver.Strategies
import System.Environment (getArgs)
import System.Exit (die)
import System.Mem (performGC)
import Text.Printf (printf)
import Text.Read (readMaybe)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [game, algorithmText, seedText, budgetText, widthText, capacityText]
      | Just def <- lookup game games
      , Just algorithm <- parseAlgorithm algorithmText
      , Just seed <- readMaybe seedText :: Maybe Integer
      , seed >= 0 && seed <= toInteger (maxBound :: Word64)
      , Just budget <- readMaybe budgetText, budget >= 0
      , Just width <- readMaybe widthText, width > 0
      , Just capacity <- readMaybe capacityText, capacity > 0 -> do
          enabled <- getRTSStatsEnabled
          unless enabled (die "Run with +RTS -T to enable allocation/GC statistics")
          board <- either die pure (newGame def (fromInteger seed))
          -- Force the complete deal before measuring the search.
          _ <- evaluate (length (show board))
          performGC
          before <- getRTSStats
          start <- getMonotonicTimeNSec
          let report = searchWith algorithm (SearchConfig budget width capacity) def board
          _ <- evaluate (length (show report))
          end <- getMonotonicTimeNSec
          -- Validation is outside search timing; errors fail the benchmark run.
          case winningActions report of
            Nothing -> pure ()
            Just actions -> do
              final <- either die pure (foldM (applyAction def) board actions)
              unless (won def final) (die "Search returned a non-winning path")
          performGC
          after <- getRTSStats
          let field name value = show name ++ ":" ++ value
              number name value = field name (show value)
          putStrLn ("{" ++ intercalate ","
            [field "game" (show game), field "algorithm" (show algorithmText)
            ,number "seed" seed, field "status" (show (show (stopReason report)))
            ,field "actions" (maybe "null" (show . length) (winningActions report))
            ,field "search_seconds" (printf "%.9f" (fromIntegral (end - start) / 1e9 :: Double))
            ,number "expansions" (expansions report)
            ,number "shortening_expansions" (shorteningExpansions report)
            ,number "generated_transitions" (generatedTransitions report)
            ,number "peak_frontier" (peakFrontier report)
            ,number "peak_visited" (peakVisited report)
            ,number "discarded_nodes" (discardedNodes report)
            ,number "allocated_bytes" (allocated_bytes after - allocated_bytes before)
            ,number "max_live_bytes" (max_live_bytes after)
            ,field "gc_seconds" (printf "%.9f" (fromIntegral (gc_elapsed_ns after - gc_elapsed_ns before) / 1e9 :: Double))
            ,field "solution" (show (maybe "" show (winningActions report)))] ++ "}")
    _ -> die "Usage: solitaire-bench GAME ALGORITHM SEED BUDGET FRONTIER_WIDTH VISITED_CAPACITY +RTS -T"
