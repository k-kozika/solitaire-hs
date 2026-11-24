module BeamSpec (tests) where

import Control.Monad (foldM, forM_, unless)
import qualified Solitaire.Solver.Rules as Rules
import qualified Solitaire.Solver.Strategies as Strategies
import qualified Data.Map.Strict as Map
import qualified Data.ByteString as Bytes
import Solitaire.Engine
import Solitaire.Games.Spider (spider)
import Solitaire.Solver.Beam
import System.Exit (die)

tests :: IO ()
tests = do
  let up r s = Entry Up (Card r s)
      board = Map.fromList $
        [(Pile Foundation n, map (`up` s) [Ace .. King]) | (n, s) <- zip [1 .. 7] (deckSuits spider)] ++
        [(Pile Foundation 8, []), (Pile Stock 1, [])] ++
        [(Pile Tableau n, case n of
            1 -> [up Ace Spades]
            2 -> map (`up` Spades) [Two .. King]
            _ -> []) | n <- [1 .. 10]]
      one = searchBeam (BeamLimits 1 1 1) spider board
  actions <- maybe (die "Spider endgame was not solved") pure (beamActions one)
  final <- either die pure (foldM (applyAction spider) board actions)
  check "Spider closure solves and legally replays the last same-suit join" $
    won spider final && length actions == 1 && beamClosureScans one == 1 &&
    beamBranchExpansions one == 0 && beamClosureMoves one == 1
  check "Spider zero work cannot advance an unfinished root" $
    beamStop (searchBeam (BeamLimits 0 1 1) spider board) == BeamWorkLimit
  check "Spider already-won roots need no work" $
    beamActions (searchBeam (BeamLimits 0 1 1) spider final) == Just []
  initial <- either die pure (newGame spider 10620290963206940042)
  let limited = searchBeam (BeamLimits 100 2 20) spider initial
  check "Spider work includes closure scans and respects the combined limit" $
    beamStop limited == BeamWorkLimit &&
    beamBranchExpansions limited + beamClosureScans limited <= 100
  check "Names do not affect derived search rules or search results" $
    limited == searchBeam (BeamLimits 100 2 20) (spider {gameName = "arbitrary"}) initial
  customDefinitions
  keyEncoding
  recoverySearch
  alternativeJoins
  regression <- either die pure (newGame spider 542614340635066467)
  let result = searchBeam defaultBeamLimits spider regression
  solution <- maybe (die "Four-suit Spider regression did not solve") pure (beamActions result)
  solved <- either die pure (foldM (applyAction spider) regression solution)
  check "A complete random four-suit Spider deal replays to victory within the work budget" $
    won spider solved && beamBranchExpansions result > 0 &&
    beamBranchExpansions result + beamClosureScans result <= beamWorkLimit defaultBeamLimits
  check "Macro paths replace a longer arrival at the same state" $
    beamShorterReplacements result > 0
  slicedSearches

check :: String -> Bool -> IO ()
check label ok = unless ok (die ("FAILED: " ++ label))

slicedSearches :: IO ()
slicedSearches = do
  initial <- either die pure (newGame spider 542614340635066467)
  forM_ [RankedBeam, QualityDiverseBeam, DiverseBeam] $ \policy -> do
    let limits = BeamLimits 3000 8 30
        expected = searchBeamWith policy limits spider initial
        start = newBeamSearchWith policy limits spider initial
        loop previous (budget : rest) search = case advanceBeamSearch budget search of
          (BeamFinished result, _) -> pure result
          (BeamSearching used, next) -> do
            check "A beam slice never exceeds its additional work allowance" $
              used >= previous && used - previous <= max 0 budget
            loop used rest next
        loop _ [] _ = die "Missing beam slice budgets"
    check "Zero work preserves a fresh beam continuation" $
      fst (advanceBeamSearch 0 start) == BeamSearching 0
    actual <- loop 0 (cycle [0, 1, 3, 17, 32]) start
    check "Sliced closure, layers and recovery reproduce the complete beam trace" (actual == expected)
    check "Advancing a beam snapshot does not change the original reference" $
      fst (advanceBeamSearch 0 start) == BeamSearching 0

-- Key bytes also drive tie-breaking, so preserve the format as well as equality.
keyEncoding :: IO ()
keyEncoding = do
  let a = Pile Cell 7
      b = Pile Cell 12
      stock = Pile Stock 19
      up r s = Entry Up (Card r s)
      def = spider {stockRule = NoStock, automatic = [], goal = Clear Cell,
        transfers = [Transfer (GroupPiles Cell) (GroupPiles Cell) Single EmptyOnly]}
      board = Map.fromList [(a, [Entry Down (Card King Spades)]), (b, [up Ace Clubs])]
  check "Direct group encoding preserves pile separators, face bits and symmetry order" $
    Rules.ruleKey (Rules.compileRules def board) board == Bytes.pack [0, 0, 1, 0, 104]
  let draws = def {stockRule = DrawTo stock a 1 False}
      stocked = Map.fromList [(stock, replicate 600 (Entry Down (Card Ace Spades))),
        (a, [up Ace Clubs])]
  check "Direct key encoding preserves escaped finite-stock phases" $
    Rules.ruleKey (Rules.compileRules draws stocked) stocked == Bytes.pack [255, 93, 3, 0, 0, 1]

recoverySearch :: IO ()
recoverySearch = do
  let t = Pile Tableau
      cell = Pile Cell 1
      foundation = Pile Foundation 1
      up r s = Entry Up (Card r s)
      def = spider {goal = Clear Tableau, stockRule = NoStock, automatic = []
        , transfers =
            [Transfer (ExactPile (t 1)) (ExactPile cell) AnyFaceUp EmptyOnly
            ,Transfer (ExactPile (t 2)) (ExactPile cell) Single EmptyOnly
            ,Transfer (ExactPile cell) (ExactPile foundation) Single
              (Build (Ascending AnySuit Linear) (Just Three))]}
      board = Map.fromList [(t 1, [up Ace Spades, up Two Spades]),
        (t 2, [up Three Hearts]), (cell, []), (foundation, [])]
      result = searchBeam (BeamLimits 1000 1 20) def board
  actions <- maybe (die "Recovery failed to revisit a discarded root slice") pure (beamActions result)
  final <- either die pure (foldM (applyAction def) board actions)
  check "Narrow beam recovers a winning slice after a higher-scoring dead end" $
    won def final && beamRecoveries result > 0 && beamRecoveredNodes result > 0
  check "Recovery remains bounded and is not an exhaustion proof" $
    beamBranchExpansions result + beamClosureScans result <= 1000 && beamPeakReserve result <= 4096

alternativeJoins :: IO ()
alternativeJoins = do
  let t = Pile Tableau
      f = Pile Foundation
      up r = Entry Up (Card r Spades)
      order = Descending SameSuit Linear
      def = spider {gameName = "data-defined ambiguous joins", goal = Clear Tableau,
        stockRule = NoStock,
        automatic = [CollectRun Tableau Foundation order 3 True],
        transfers =
          [Transfer (ExactPile (t 1)) (ExactPile (t n)) Single (Build order Nothing) | n <- [2, 3]] ++
          [Transfer (ExactPile (t 2)) (ExactPile (f 2)) Single (Build order (Just Two))]}
      board = Map.fromList [(t 1, [up Ace]), (t 2, [up Two]),
        (t 3, [up Two, up Three]), (f 1, []), (f 2, [])]
      limits = BeamLimits 1000 4 20
      ranked = searchBeamWith RankedBeam limits def board
      diverse = searchBeamWith DiverseBeam limits def board
      quality = searchBeamWith QualityDiverseBeam limits def board
  check "A uniquely committed greedy join can lose a winning alternative" $
    beamStop ranked == BeamPruned
  check "Quality diversity keeps greedy closure without adding raw alternatives" $
    beamStop quality == BeamPruned && beamClosureAlternatives quality == 0
  check "The default beam policy is quality diversity" $
    searchBeam limits def board == quality
  actions <- maybe (die "Unclosed alternative failed to recover another join") pure (beamActions diverse)
  final <- either die pure (foldM (applyAction def) board actions)
  check "Alternative closure order is recovered using only definition data" $
    won def final && beamClosureAlternatives diverse > 0 &&
    beamBranchExpansions diverse + beamClosureScans diverse <= beamWorkLimit limits
  check "Alternative policy also ignores game names" $
    diverse == searchBeamWith DiverseBeam limits (def {gameName = "renamed"}) board
  check "Quality diversity also ignores game names" $
    quality == searchBeamWith QualityDiverseBeam limits (def {gameName = "renamed"}) board

customDefinitions :: IO ()
customDefinitions = do
  let order = Ascending AlternatingColors Linear
      stock = Pile Waste 17
      a = Pile Cell 7
      b = Pile Cell 12
      c = Pile Cell 19
      f = Pile Foundation
      entries inverted = [Entry Up (Card r (if even i /= inverted then Spades else Hearts))
        | (i, r) <- zip [0 :: Int ..] [King, Queen .. Ace]]
      stack = entries False
      def = Definition
        { gameName = "spider" -- Deliberately misleading: rules, not this label, govern search.
        , deckSuits = [Spades, Hearts]
        , layout = [(Waste, 1), (Cell, 3), (Foundation, 2)]
        , fixedCards = [], initialDeal = [], reservePile = Just stock
        , transfers = [Transfer (GroupPiles Cell) (GroupPiles Cell)
            (Run order) (Build (Ascending AnySuit Linear) Nothing)]
        , stockRule = DealAcross stock Cell True
        , automatic = [RevealTop Cell, CollectRun Cell Foundation order 13 True]
        , goal = CollectAll Foundation }
      board = Map.fromList [(stock, []), (a, take 1 stack), (b, drop 1 stack), (c, [])
        , (f 1, entries True), (f 2, [])]
      solved = searchBeam (BeamLimits 1 4 10) def board
  actions <- maybe (die "Non-preset ascending alternating-color definition did not solve") pure (beamActions solved)
  end <- either die pure (foldM (applyAction def) board actions)
  check "Closure follows data-defined group, sparse pile IDs, direction and relation" $
    actions == [Move 1 a b] && won def end && beamClosureScans solved == 1
  let selected = take 3 stack
      used = [card | Entry _ card <- selected]
      remaining = [Entry Down (Card r s) | s <- deckSuits def, r <- [Ace .. King], Card r s `notElem` used]
      shortDef = def {stockRule = NoStock, goal = Clear Cell
        , automatic = [RevealTop Cell, CollectRun Cell Foundation order 3 True]}
      shortBoard = Map.fromList [(stock, remaining), (a, take 1 selected), (b, drop 1 selected)
        , (c, []), (f 1, []), (f 2, [])]
      shortResult = searchBeam (BeamLimits 1 4 10) shortDef shortBoard
  shortActions <- maybe (die "Data-defined three-card collection did not solve") pure (beamActions shortResult)
  shortEnd <- either die pure (foldM (applyAction shortDef) shortBoard shortActions)
  check "Collection length and Clear goals come from the definition" $
    shortActions == [Move 1 a b] && won shortDef shortEnd
  let multiDef = def {stockRule = NoStock
        , automatic = automatic def ++ [CollectRun Cell Stock order 13 True]}
      multiBoard = Map.insert (Pile Stock 1) [] (Map.insert (Pile Stock 2) [] board)
      redistributed = Map.insert (f 1) [] (Map.insert (Pile Stock 1) (pileCards board (f 1)) multiBoard)
      multiRules = Rules.compileRules multiDef multiBoard
  check "Different automatic sink distributions stay distinct" $
    Rules.ruleKey multiRules multiBoard /= Rules.ruleKey multiRules redistributed
  let weighted = Strategies.searchWith Strategies.WeightedAStar
        (Strategies.SearchConfig 100 4 100) def board
  weightedActions <- maybe (die "Rule-derived weighted search failed the custom definition") pure
    (Strategies.winningActions weighted)
  weightedEnd <- either die pure (foldM (applyAction def) board weightedActions)
  check "Weighted heuristics also interpret custom collection sequences" (won def weightedEnd)
  let one = Descending AnySuit Cyclic
      cyclic = [Entry Up (Card r Spades) | r <- [King, Ace, Two]]
      hidden = Entry Down (Card Three Spades)
  check "Sequence-prefix interpretation supports cyclic order and stops at hidden cards" $
    sequencePrefix one (cyclic ++ [hidden]) == (cyclic, [hidden])
  let natural = def {gameName = "three columns", reservePile = Just (Pile Waste 1)
        , stockRule = DealAcross (Pile Waste 1) Cell True
        , initialDeal = [(Pile Cell n, Up) | n <- [1 .. 3]]}
  initial <- either die pure (newGame natural 42)
  dealt <- either die pure (applyAction natural initial Draw)
  let rules = Rules.compileRules natural initial
      swap left right x = Map.insert left (pileCards x right) (Map.insert right (pileCards x left) x)
      p = Pile Cell 1
      q = Pile Cell 2
      waste = Pile Waste 1
      drained = Map.insert waste [] (Map.adjust
        (map (\(Entry _ card) -> Entry Up card) (pileCards initial waste) ++) p initial)
  check "Stock phase derives three destinations and 26 cards from data" $
    Rules.rulePhase rules initial == 8 && Rules.rulePhase rules dealt == 7
  let largeDraw = natural {stockRule = DrawTo waste p maxBound False}
  check "A data-defined large draw count cannot overflow stock phase arithmetic" $
    Rules.rulePhase (Rules.compileRules largeDraw initial) initial == 1
  check "Columns stay distinct before deals and become interchangeable after stock drains" $
    Rules.ruleKey rules initial /= Rules.ruleKey rules (swap p q initial) &&
    Rules.ruleKey rules drained == Rules.ruleKey rules (swap p q drained)
  let exact = natural {transfers = Transfer (ExactPile p) (GroupPiles Cell)
        Single EmptyOnly : transfers natural}
      exactRules = Rules.compileRules exact initial
  check "Exact selectors prohibit column normalization even after the final deal" $
    Rules.ruleKey exactRules drained /= Rules.ruleKey exactRules (swap p q drained)
  let refill = natural {transfers = Transfer (GroupPiles Cell) (ExactPile waste)
        Single EmptyOnly : transfers natural}
      refillRules = Rules.compileRules refill initial
      changedStock = Map.adjust reverse waste initial
  check "Refillable stock retains complete card order in search identity" $
    Rules.ruleKey refillRules initial /= Rules.ruleKey refillRules changedStock
  let tight = natural {layout = [(Waste, 1), (Cell, 3), (Foundation, 1)]}
      tightBoard = Map.fromList [(waste, []), (p, entries False), (q, entries True)
        , (Pile Cell 3, []), (f 1, [])]
      tightRules = Rules.compileRules tight tightBoard
  check "Insufficient collection capacity preserves order-sensitive columns" $
    Rules.ruleKey tightRules tightBoard /= Rules.ruleKey tightRules (swap p q tightBoard)
