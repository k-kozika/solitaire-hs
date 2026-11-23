module Main (main) where

import Control.Monad (foldM, forM_, unless)
import Solitaire.Engine
import Solitaire.Games (games)
import Solitaire.Solver.Beam

main :: IO ()
main = do
  forM_ games $ \(_, def) -> forM_ [7, 42] $ \seed -> do
    root <- either fail pure (newGame def seed)
    forM_ [0, 1, 2, 13, 97, 4096, 8200] $ \budget -> do
      let limits = BeamLimits budget 8 100
          result = searchBeamPortfolio limits def root
      unless (beamBranchExpansions result + beamClosureScans result <= budget)
        (fail ("portfolio exceeded shared budget: " ++ show (seed, budget, result)))
      unless (result == searchBeamPortfolio limits (def {gameName = "renamed"}) root)
        (fail "portfolio depends on game name")
      case beamActions result of
        Nothing -> pure ()
        Just actions -> do
          final <- either fail pure (foldM (applyAction def) root actions)
          unless (won def final) (fail "invalid portfolio solution")
  putStrLn "Portfolio: shared budget, renamed definitions, and winning-path replay pass (84 cases)."
