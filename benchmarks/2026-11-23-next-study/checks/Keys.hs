module Main (main) where

import Control.Monad (forM_)
import qualified Data.Map.Strict as Map
import Data.Word (Word64)
import Solitaire.Engine
import Solitaire.Games (games)
import qualified Solitaire.Solver.Rules as Rules

main :: IO ()
main = forM_ games $ \(name, def) -> forM_ [0 .. 9 :: Word64] $ \seed -> do
  board <- either fail pure (newGame def seed)
  walk (name ++ show seed) def 100 seed board
  let sparse (Pile group n) = Pile group (3 * n + 2)
      sparseStock NoStock = NoStock
      sparseStock (DrawTo a b n r) = DrawTo (sparse a) (sparse b) n r
      sparseStock (DealAcross a g r) = DealAcross (sparse a) g r
  walk (name ++ "/sparse" ++ show seed) (def {stockRule = sparseStock (stockRule def)})
    30 seed (Map.mapKeys sparse board)

walk :: String -> Definition -> Int -> Word64 -> Board -> IO ()
walk name def count initialSeed root = go count initialSeed root
  where
    rules = Rules.compileRules def root
    go 0 _ _ = pure ()
    go n seed board = do
      print (name, n, Rules.ruleKey rules board)
      let edges = legalTransitions def board
      case edges of
        [] -> pure ()
        _ -> let nextSeed = seed * 6364136223846793005 + 1442695040888963407
                 chosen = fromIntegral (nextSeed `mod` fromIntegral (length edges))
             in go (n - 1) nextSeed (snd (edges !! chosen))
