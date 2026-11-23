module Main (main) where

import Control.Monad (forM_, unless)
import qualified Data.Map.Strict as Map
import Data.Word (Word64)
import Solitaire.Engine
import Solitaire.Games (games)
import qualified Solitaire.Solver.Rules as Rules

main :: IO ()
main = forM_ games $ \(name, def) -> forM_ [0 .. 2 :: Word64] $ \seed -> do
  board <- either fail pure (newGame def seed)
  walk (name ++ show seed) def 60 seed board
  let duplicate = def {transfers = transfers def ++ reverse (transfers def)}
      sparse (Pile group n) = Pile group (3 * n + 2)
      selector (ExactPile p) = ExactPile (sparse p)
      selector (GroupPiles g) = GroupPiles g
      transfer (Transfer a b c d) = Transfer (selector a) (selector b) c d
      stock NoStock = NoStock
      stock (DrawTo a b n r) = DrawTo (sparse a) (sparse b) n r
      stock (DealAcross a g r) = DealAcross (sparse a) g r
  walk (name ++ "/duplicate" ++ show seed) duplicate 30 seed board
  walk (name ++ "/sparse" ++ show seed)
    (def {stockRule = stock (stockRule def), transfers = map transfer (transfers def)})
    30 seed (Map.mapKeys sparse board)

walk :: String -> Definition -> Int -> Word64 -> Board -> IO ()
walk name def count initialSeed root = go count initialSeed root
  where
    plan = compileTransitions def root
    rules = Rules.compileRules def root
    go 0 _ _ = pure ()
    go n seed board = do
      let moves = Draw : [Move k a b | a <- Map.keys board, b <- Map.keys board, a /= b,
            k <- [1 .. length (pileCards board a)]]
          expected = [(a, next) | a <- moves, Right next <- [applyAction def board a]]
          actual = plannedTransitions plan board
      unless (expected == actual) (fail (name ++ ": transitions differ from exhaustive applyAction"))
      print (name, n, Rules.ruleKey rules board, actual)
      case actual of
        [] -> pure ()
        _ -> let nextSeed = seed * 6364136223846793005 + 1442695040888963407
                 chosen = fromIntegral (nextSeed `mod` fromIntegral (length actual))
             in go (n - 1) nextSeed (snd (actual !! chosen))
