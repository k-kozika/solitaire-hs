module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (foldM, unless)
import Data.List (intercalate)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Stats
import Solitaire.Engine
import Solitaire.Games.Spider (spider)
import Solitaire.Solver.Spider
import System.Environment (getArgs)
import System.Exit (die)
import System.Mem (performGC)
import Text.Printf (printf)
import Text.Read (readMaybe)

main :: IO ()
main = do
  args <- getArgs
  case args of
    ["spider", "spider-beam", seedText, workText, widthText, depthText]
      | Just seed <- readMaybe seedText :: Maybe Integer
      , seed >= 0 && seed <= toInteger (maxBound :: Word64)
      , Just work <- bounded workText, Just width <- bounded widthText
      , Just depth <- bounded depthText, width > 0, depth > 0 -> do
          enabled <- getRTSStatsEnabled
          unless enabled (die "Run with +RTS -T")
          initial <- either die pure (newGame spider (fromInteger seed))
          _ <- evaluate (length (show initial))
          performGC
          before <- getRTSStats
          start <- getMonotonicTimeNSec
          let result = searchSpider (SpiderLimits work width depth) initial
          _ <- evaluate (length (show result))
          end <- getMonotonicTimeNSec
          case spiderActions result of
            Nothing -> pure ()
            Just actions -> do
              final <- either die pure (foldM (applyAction spider) initial actions)
              unless (won spider final) (die "Spider path failed replay validation")
          performGC
          after <- getRTSStats
          let status = case spiderStop result of
                SpiderSolved -> "Victory"
                SpiderWorkLimit -> "ExpansionLimit"
                SpiderPruned -> "Pruned"
              field name value = show name ++ ":" ++ value
              number name value = field name (show value)
              seconds name value = field name (printf "%.9f" (fromIntegral value / 1e9 :: Double))
          putStrLn ("{" ++ intercalate ","
            [field "game" (show "spider"), field "algorithm" (show "spider-beam")
            ,number "seed" seed, field "status" (show status)
            ,field "actions" (maybe "null" (show . length) (spiderActions result))
            ,seconds "search_seconds" (end - start)
            ,number "expansions" (spiderBranchExpansions result + spiderClosureScans result)
            ,number "branch_expansions" (spiderBranchExpansions result)
            ,number "closure_scans" (spiderClosureScans result)
            ,number "closure_moves" (spiderClosureMoves result)
            ,number "generated_transitions" (spiderGenerated result)
            ,number "peak_frontier" (spiderPeakFrontier result)
            ,number "peak_visited" (spiderPeakVisited result)
            ,number "best_collected" (spiderBestCollected result)
            ,number "allocated_bytes" (allocated_bytes after - allocated_bytes before)
            ,number "max_live_bytes" (max_live_bytes after)
            ,seconds "gc_seconds" (gc_elapsed_ns after - gc_elapsed_ns before)
            ,field "solution" (show (maybe "" show (spiderActions result)))] ++ "}")
    _ -> die "Usage: solitaire-spider-bench spider spider-beam SEED WORK_LIMIT BEAM_WIDTH DEPTH_LIMIT +RTS -T"
  where
    bounded text = do
      n <- readMaybe text :: Maybe Integer
      if n >= 0 && n <= toInteger (maxBound :: Int) then Just (fromInteger n) else Nothing
