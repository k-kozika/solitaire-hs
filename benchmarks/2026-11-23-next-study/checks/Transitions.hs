module Main (main) where

import Control.Monad (forM_, unless)
import qualified Data.Map.Strict as Map
import Data.Word (Word64)
import Solitaire.Engine
import Solitaire.Games (games)

main :: IO ()
main = do
  forM_ games $ \(name, def) -> forM_ [0 .. 9 :: Word64] $ \seed -> do
    board <- either fail pure (newGame def seed)
    walk name def 100 seed board
    let duplicateRules = def {transfers = transfers def ++ reverse (transfers def)}
    walk (name ++ "/overlap") duplicateRules 30 seed board
    let sparse (Pile group n) = Pile group (3 * n + 2)
        sparseStock NoStock = NoStock
        sparseStock (DrawTo a b n r) = DrawTo (sparse a) (sparse b) n r
        sparseStock (DealAcross a g r) = DealAcross (sparse a) g r
    walk (name ++ "/sparse") (def {stockRule = sparseStock (stockRule def)})
      30 seed (Map.mapKeys sparse board)
  putStrLn "Compiled transitions match all actions, their order and successor boards: 6 games x 10 seeds x up to 160 states."

walk :: String -> Definition -> Int -> Word64 -> Board -> IO ()
walk name def count initialSeed root = go count initialSeed root
  where
    plan = compileTransitions def root
    go 0 _ _ = pure ()
    go n seed board = do
      let old = legalTransitions def board
          new = plannedTransitions plan board
      unless (old == new) (fail (name ++ ": transition mismatch at " ++ show n))
      case old of
        [] -> pure ()
        _ -> let nextSeed = seed * 6364136223846793005 + 1442695040888963407
                 chosen = fromIntegral (nextSeed `mod` fromIntegral (length old))
             in go (n - 1) nextSeed (snd (old !! chosen))
