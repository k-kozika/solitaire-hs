module Main (main) where

import Data.Char (toLower)
import Data.List (intercalate)
import Data.Word (Word64)
import Solitaire.Engine
import Solitaire.Games (games)
import Solitaire.Solver
import System.Environment (getArgs)
import System.Exit (die)
import Text.Read (readMaybe)

main :: IO ()
main = do
  arguments <- getArgs
  let (beam, positional) = case arguments of
        "--beam" : rest -> (Just QualityDiverseBeam, rest)
        "--beam-quality" : rest -> (Just QualityDiverseBeam, rest)
        "--beam-ranked" : rest -> (Just RankedBeam, rest)
        "--beam-diverse" : rest -> (Just DiverseBeam, rest)
        _ -> (Nothing, arguments)
  case positional of
    [name, seedText, budgetText]
      | Just def <- lookup (map toLower name) games
      , Just seed <- readMaybe seedText
      , seed >= 0 && seed <= toInteger (maxBound :: Word64)
      , Just budget <- readMaybe budgetText
      , budget >= 0 && budget <= toInteger (maxBound :: Int) ->
          case newGame def (fromInteger seed) of
            Left err -> die err
            Right board | Just policy <- beam -> reportBeam (searchBeamWith policy
              (defaultBeamLimits {beamWorkLimit = fromInteger budget}) def board)
            Right board -> report (solve (fromInteger budget) def board)
    _ -> die ("Usage: solitaire-solve [--beam|--beam-quality|--beam-ranked|--beam-diverse] (" ++ intercalate "|" (map fst games) ++ ") SEED BUDGET")

reportBeam :: BeamResult -> IO ()
reportBeam result = case beamActions result of
  Just actions -> report (Solved actions)
  Nothing -> putStrLn "Search stopped without a solution; solvability is undetermined."

report :: SearchResult -> IO ()
report (Solved actions) = do
  putStrLn ("Solved in " ++ show (length actions) ++ " actions.")
  mapM_ print actions
report Exhausted = putStrLn "No solution in the reachable state space."
report LimitReached = putStrLn "Search limit reached."
