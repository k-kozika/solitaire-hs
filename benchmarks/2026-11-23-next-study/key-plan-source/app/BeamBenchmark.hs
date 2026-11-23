module Main (main) where

import Control.Exception (evaluate)
import Control.Monad (foldM, unless)
import Data.List (intercalate)
import Data.Word (Word64)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Stats
import Solitaire.Engine
import Solitaire.Games (games)
import Solitaire.Solver.Beam
import System.Environment (getArgs)
import System.Exit (die)
import System.Mem (performGC)
import Text.Printf (printf)
import Text.Read (readMaybe)

main :: IO ()
main = do
  args <- getArgs
  case args of
    [game, algorithm, seedText, workText, widthText, depthText]
      | Just policy <- lookup algorithm [("beam", RankedBeam), ("beam-diverse", DiverseBeam)]
      , Just def <- lookup game games
      , Just seed <- readMaybe seedText :: Maybe Integer
      , seed >= 0 && seed <= toInteger (maxBound :: Word64)
      , Just work <- bounded workText, Just width <- bounded widthText
      , Just depth <- bounded depthText, width > 0, depth > 0 -> do
          enabled <- getRTSStatsEnabled
          unless enabled (die "Run with +RTS -T")
          initial <- either die pure (newGame def (fromInteger seed))
          _ <- evaluate (length (show initial))
          performGC
          before <- getRTSStats
          start <- getMonotonicTimeNSec
          let result = searchBeamWith policy (BeamLimits work width depth) def initial
          _ <- evaluate (length (show result))
          end <- getMonotonicTimeNSec
          case beamActions result of
            Nothing -> pure ()
            Just actions -> do
              final <- either die pure (foldM (applyAction def) initial actions)
              unless (won def final) (die "Beam path failed replay validation")
          performGC
          after <- getRTSStats
          let status = case beamStop result of
                BeamSolved -> "Victory"
                BeamWorkLimit -> "ExpansionLimit"
                BeamPruned -> "Pruned"
              field name value = show name ++ ":" ++ value
              number name value = field name (show value)
              seconds name value = field name (printf "%.9f" (fromIntegral value / 1e9 :: Double))
          putStrLn ("{" ++ intercalate ","
            [field "game" (show game), field "algorithm" (show algorithm)
            ,number "seed" seed, field "status" (show status)
            ,field "actions" (maybe "null" (show . length) (beamActions result))
            ,seconds "search_seconds" (end - start)
            ,number "expansions" (beamBranchExpansions result + beamClosureScans result)
            ,number "branch_expansions" (beamBranchExpansions result)
            ,number "closure_scans" (beamClosureScans result)
            ,number "closure_moves" (beamClosureMoves result)
            ,number "generated_transitions" (beamGenerated result)
            ,number "peak_frontier" (beamPeakFrontier result)
            ,number "peak_visited" (beamPeakVisited result)
            ,number "best_progress" (beamBestProgress result)
            ,number "recoveries" (beamRecoveries result)
            ,number "recovered_nodes" (beamRecoveredNodes result)
            ,number "peak_reserve" (beamPeakReserve result)
            ,number "shorter_replacements" (beamShorterReplacements result)
            ,number "closure_alternatives" (beamClosureAlternatives result)
            ,number "cache_hits" (beamCacheHits result)
            ,number "avoided_closure_scans" (beamAvoidedClosureScans result)
            ,number "scheduled_recoveries" (beamScheduledRecoveries result)
            ,number "peak_candidates" (beamPeakCandidates result)
            ,number "allocated_bytes" (allocated_bytes after - allocated_bytes before)
            ,number "max_live_bytes" (max_live_bytes after)
            ,seconds "gc_seconds" (gc_elapsed_ns after - gc_elapsed_ns before)
            ,field "solution" (show (maybe "" show (beamActions result)))] ++ "}")
    _ -> die "Usage: solitaire-beam-bench GAME (beam|beam-diverse) SEED WORK_LIMIT BEAM_WIDTH DEPTH_LIMIT +RTS -T"
  where
    bounded text = do
      n <- readMaybe text :: Maybe Integer
      if n >= 0 && n <= toInteger (maxBound :: Int) then Just (fromInteger n) else Nothing
