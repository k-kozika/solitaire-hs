module SolverSpec (tests) where

import Control.Monad (foldM, forM_, unless)
import Data.List (permutations)
import qualified Data.Map.Strict as Map
import qualified Data.Sequence as Seq
import qualified Data.Set as Set
import Solitaire.Engine
import Solitaire.Games (grandfathersClock, klondike, spider)
import qualified Solitaire.Solver as S
-- Compiled as a test home module; the library keeps this module hidden.
import qualified Solitaire.Solver.Internal as I
import System.Exit (die)

tests :: IO ()
tests = do
  symmetry
  referenceAgreement
  shorterArrivals
  loopRemoval
  shorteningBudgets
  shortestCache

check :: String -> Bool -> IO ()
check label ok = unless ok (die ("FAILED: " ++ label))

up, down :: Rank -> Suit -> Entry
up r s = Entry Up (Card r s)
down r s = Entry Down (Card r s)

t, f :: Int -> Pile
t = Pile Tableau
f = Pile Foundation

stock, waste :: Pile
stock = Pile Stock 1
waste = Pile Waste 1

swap :: Pile -> Pile -> Board -> Board
swap a b board = Map.insert a (pileCards board b) (Map.insert b (pileCards board a) board)

internal :: Definition -> Board -> I.Solver
internal = I.newSolver I.defaultSolverLimits

active :: I.Solver -> I.Search
active s = I.searches s Map.! I.selected s

replay :: Definition -> Board -> [Action] -> IO Board
replay def board actions = either die pure (foldM (applyAction def) board actions)

solutionOf :: S.SearchProgress -> IO [Action]
solutionOf (S.Finished (S.Solved actions) _) = pure actions
solutionOf other = die ("Expected a solution: " ++ show other)

symmetry :: IO ()
symmetry = do
  let board = Map.fromList [(t 1, [up King Spades]), (t 2, []), (f 1, []), (stock, []), (waste, [])]
      solver = internal klondike board
      key = I.searchKey solver
  check "Whole King-column swaps are one search state" $
    key board == key (swap (t 1) (t 2) board) &&
    fst (S.advance 10 (S.newSolver S.defaultSolverLimits klondike board)) == S.Finished S.Exhausted 1
  let covered = Map.insert (t 1) [up King Spades, down Ace Hearts] board
  revealed <- either die pure (applyAction klondike covered (Move 1 (t 1) (t 2)))
  check "A King move exposing a hidden card remains a distinct state" $
    key covered /= key revealed && pileCards revealed (t 1) == [up Ace Hearts]
  forM_ [Tableau, Cell, Foundation] $ \group -> do
    let p = Pile group
        a = Map.fromList [(p 1, [up King Spades, down Ace Hearts]), (p 2, [])]
    check "Interchangeable groups retain full hidden identities and faces" $
      key a == key (swap (p 1) (p 2) a) &&
      key a /= key (Map.insert (p 1) [up King Spades, down Two Hearts] a) &&
      key a /= key (Map.insert (p 1) [up King Spades, up Ace Hearts] a) &&
      key a /= key (Map.insert (p 1) [down Ace Hearts, up King Spades] a)
  let stocks = Map.fromList [(stock, [down Ace Spades]), (Pile Stock 2, [down Two Hearts])]
  check "Stock order and stock pile positions are never normalized" $
    key stocks /= key (swap stock (Pile Stock 2) stocks)
  check "Rule-sensitive groups are excluded as a whole" $
    I.interchangeable klondike == [Tableau, Cell, Foundation] &&
    I.interchangeable spider == [Cell] &&
    I.interchangeable grandfathersClock == [Tableau, Cell]
  let exactDef = klondike {goal = Clear Tableau, stockRule = NoStock, automatic = [], transfers =
        [Transfer (ExactPile (t 1)) (GroupPiles Tableau) Single EmptyOnly,
         Transfer (ExactPile (t 2)) (GroupPiles Foundation) Single
           (Build (Ascending SameSuit Linear) Nothing)]}
  check "Exact source selectors preserve a necessary column-specific route" $
    S.solve 10 exactDef board == S.Solved [Move 1 (t 1) (t 2), Move 1 (t 2) (f 1)]
  let exactTarget = klondike {transfers =
        [Transfer (GroupPiles Foundation) (ExactPile (t 1)) Single EmptyOnly]}
      drawTo = klondike {stockRule = DrawTo (t 1) waste 1 True}
  check "Exact destinations and individually named stock-rule piles disable normalization" $
    Tableau `notElem` I.interchangeable exactTarget && Tableau `notElem` I.interchangeable drawTo
  forM_ [spider {automatic = []}, spider {stockRule = NoStock}] $ \def ->
    check "Spider dealing and automatic collection independently distinguish columns" $
      fst (S.advance 20 (S.newSolver S.defaultSolverLimits def board)) == S.Finished S.Exhausted 2
  let foundations = Map.fromList [(t 1, []), (f 1, [up King Spades]), (f 2, [])]
      collection = spider {stockRule = NoStock, transfers =
        [Transfer (GroupPiles Foundation) (GroupPiles Foundation) Single EmptyOnly]}
  check "Automatic collection destinations stay distinct" $
    fst (S.advance 20 (S.newSolver S.defaultSolverLimits collection foundations)) == S.Finished S.Exhausted 2
  let clock = internal grandfathersClock board
      clockBoard = Map.fromList [(f 1, [up Ten Hearts]), (f 2, [up Jack Spades])]
  check "Clock foundation numbers remain significant" $
    I.searchKey clock clockBoard /= I.searchKey clock (swap (f 1) (f 2) clockBoard)

-- Exact-board breadth-first reference: no search keys, heuristics or proof cache.
referenceDistances :: Definition -> Board -> Map.Map Board Int
referenceDistances def board = go (Seq.singleton board) (Map.singleton board 0)
  where
    go queue visited = case Seq.viewl queue of
      Seq.EmptyL -> visited
      current Seq.:< rest ->
        let depth = visited Map.! current
            step (pending, known) (_, next)
              | Map.member next known = (pending, known)
              | otherwise = (pending Seq.|> next, Map.insert next (depth + 1) known)
            (ready, seen) = foldl step (rest, visited) (legalTransitions def current)
        in go ready seen

referenceAgreement :: IO ()
referenceAgreement = do
  let base = klondike {goal = Clear Tableau, stockRule = NoStock}
      noExit = base {transfers = take 1 (transfers base)}
      boards = [Map.fromList [(t 1, a), (t 2, b), (f 1, [])]
        | cards <- permutations [up Ace Spades, up Two Hearts, up King Spades]
        , n <- [0 .. 3], let (a, b) = splitAt n cards]
      hidden = Map.fromList [(t 1, [up King Spades, down Ace Hearts]), (t 2, []), (f 1, [])]
  forM_ [base, noExit] $ \def -> forM_ (hidden : boards) $ \board -> do
    let expected = any (won def) (Map.keys (referenceDistances def board))
    case S.solve 5000 def board of
      S.Solved actions -> do
        end <- replay def board actions
        check "Normalized search agrees with exact reference on winning finite boards" (expected && won def end)
      S.Exhausted -> check "Normalized search agrees with exact reference on losing finite boards" (not expected)
      S.LimitReached -> die "FAILED: Finite reference fixture exceeded its budget"

shorterArrivals :: IO ()
shorterArrivals = do
  let def = klondike {deckSuits = [Spades], automatic = [], stockRule = NoStock, transfers =
        [Transfer (GroupPiles Tableau) (GroupPiles Tableau) AnyFaceUp
           (Build (Descending AnySuit Cyclic) Nothing),
         Transfer (ExactPile (t 1)) (ExactPile (t 1)) Single EmptyOnly]}
      board = Map.fromList [(t 1, []), (t 2, [up Two Spades]),
        (t 3, map (`up` Spades) [Ace, Three, Four, Five, Six]), (f 1, [])]
      initial = internal def board
      run improvements s =
        let (p, next) = I.advance 1 s
            decreased = length [() | (key, (depth, _)) <- Map.toList (I.seen (active next)),
              Just (old, _) <- [Map.lookup key (I.seen (active s))], depth < old]
        in case p of
          I.Searching _ -> run (improvements + decreased) next
          _ -> (improvements + decreased, p, next)
      (updates, result, done) = run (0 :: Int) initial
      distances = referenceDistances def board
  check "Shorter arrivals update queued paths; stale paths consume no expansions" $
    updates == 14 && result == I.Finished I.Exhausted 120 && Map.size distances == 117 &&
    I.transitionGenerations (I.solverStats done) == 117
  -- 117 distinct boards are expanded, three are reopened after expansion, and
  -- the other eleven superseded queue entries never spend an expansion.
  check "Exhaustive best depths match an exact breadth-first reference" $
    all (\(depth, actual) -> Map.lookup actual distances == Just depth) (Map.elems (I.seen (active done)))
  check "Negative proofs use only retained actual representatives and the exact root" $
    Map.keysSet (I.cache done) `Set.isSubsetOf` Map.keysSet distances &&
    (Map.lookup board (I.cache done) >>= I.proven) == Just I.Exhausted

loopRemoval :: IO ()
loopRemoval = do
  let def = klondike {goal = Clear Tableau}
      board = Map.fromList [(t 1, [up King Spades]), (t 2, []), (t 3, [up Queen Hearts]),
        (f 1, [up Queen Spades]), (f 2, [up Jack Hearts])]
      actions = [Move 1 (t 1) (t 2), Move 1 (t 3) (t 2), Move 1 (t 2) (f 2), Move 1 (t 2) (f 1)]
      expected = [Move 1 (t 3) (t 1), Move 1 (t 1) (f 2), Move 1 (t 1) (f 1)]
      solver = internal def board
  positions <- maybe (die "Invalid permutation fixture") pure (I.checkedSolution solver actions)
  let (shorter, _) = I.eraseLoops solver actions positions
  end <- replay def board shorter
  check "Loop erasure renames both subsequent sources and destinations" (shorter == expected && won def end)
  let phase = I.Shortening actions positions 0 (I.targetIndex solver positions) Nothing 0
      seeded = I.putSearch (active solver)
        {I.seen = Map.empty, I.frontier = Map.empty, I.shortening = Just phase} solver
      (_, bridged) = I.advance 1 seeded
  check "BFS joins an equivalent arrangement and legally renames its suffix" $
    maybe False ((== expected) . I.solution) (I.shortening (active bridged))
  let stockBoard = Map.fromList [(stock, [down Nine Spades]), (waste, []), (t 1, [up Ace Hearts]), (f 1, [])]
      stockSolver = internal def stockBoard
      stockActions = [Draw, Draw, Move 1 (t 1) (f 1)]
  stockPositions <- maybe (die "Invalid stock loop fixture") pure (I.checkedSolution stockSolver stockActions)
  check "Exact stock cycles can be erased without normalizing stock state" $
    fst (I.eraseLoops stockSolver stockActions stockPositions) == [Move 1 (t 1) (f 1)]

-- A fixed two-suit endgame. Moving the exposed stock King to a column avoids
-- four later draws, including a recycle, while retaining the necessary draws.
shortFixture :: (Definition, Board)
shortFixture = (klondike {deckSuits = [Spades, Hearts]}, Map.fromList
  [(stock, [down Queen Spades, down Ten Hearts, down Jack Hearts, down Jack Spades,
            down King Spades, down King Hearts, down Ten Spades, down Nine Spades, down Queen Hearts])
  ,(waste, []), (t 1, [up Eight Spades]), (t 2, [up Eight Hearts]), (t 3, [up Nine Hearts])
  ,(f 1, map (`up` Spades) [Seven, Six .. Ace]), (f 2, map (`up` Hearts) [Seven, Six .. Ace])])

shorteningBudgets :: IO ()
shorteningBudgets = do
  let (def, board) = shortFixture
      initial = S.newSolver S.defaultSolverLimits def board
      (pending, saved) = S.advance 25 initial
      (finished, done) = S.advance 1000 initial
      chunks budget n s = case S.advance budget s of
        (S.Searching count, next) -> do
          check "Every slice respects its combined expansion budget" (count <= n + budget)
          chunks budget count next
        result -> pure result
  before <- case S.solve 25 def board of
    S.Solved actions -> pure actions
    other -> die ("Missing budget-end incumbent: " ++ show other)
  after <- solutionOf finished
  check "Sessions defer reporting a candidate while one-shot solve returns it at budget end" $
    pending == S.Searching 25 && fst (S.advance 0 saved) == pending &&
    fst (S.advance (-5) saved) == pending && S.solve 24 def board == S.LimitReached
  check "Bounded shortening strictly reduces actions and unnecessary stock operations" $
    length before == 25 && length after == 22 &&
    length (filter (== Draw) before) == 13 && length (filter (== Draw) after) == 9 &&
    S.shorteningExpansions (S.solverStats done) > 0 && S.shorteningExpansions (S.solverStats done) <= 512
  forM_ [before, after] $ \actions -> do
    end <- replay def board actions
    check "Both the budget-end incumbent and shortened solution win" (won def end)
  forM_ [1, 7, 32] $ \budget -> do
    (result, next) <- chunks budget 0 initial
    check "Splitting shortening budgets preserves actions, total expansions and retained work" $
      result == finished && S.solverStats next == S.solverStats done
  let checkPhase s = do
        case I.shortening (active s) of
          Just sh -> do
            let depths = maybe [] (map (\(_, _, depth) -> depth) . foldr (:) [] . I.bridgeQueue) (I.bridge sh)
            check "Per-start and depth bounds survive every shortening slice" $
              I.startExpanded sh <= 16 && all (< 4) depths && I.shorteningExpanded (active s) <= 512
          Nothing -> pure ()
        case I.advance 1 s of
          (I.Searching _, next) -> checkPhase next
          (I.Finished (I.Solved _ ) _, _) -> pure ()
          _ -> die "FAILED: Internal sliced shortening did not finish"
  checkPhase (internal def board)
  let unrelated = Map.insert (t 1) [up Ten Clubs] board
      (_, other) = S.advance 1 (S.selectBoard unrelated saved)
  check "Switching boards preserves an in-progress shortening phase" $
    fst (S.advance 1000 (S.selectBoard board other)) == finished
  let (_, internalSaved) = I.advance 26 (internal def board)
  sh <- maybe (die "Missing shortening phase") pure (I.shortening (active internalSaved))
  let bfsCost = maybe 0 (\b -> Set.size (I.bridgeSeen b) + Seq.length (I.bridgeQueue b)) (I.bridge sh)
      cost = Map.size (I.targets sh) + bfsCost
      capped = I.trim internalSaved {I.limits = I.SolverLimits 8 cost}
      (bounded, boundedSolver) = I.advance 1000 capped
  check "Shortening retention counts target keys, visited keys and queued nodes" $
    bfsCost > 0 && I.retainedEntries (I.solverStats capped) == cost &&
    Map.null (I.seen (active internalSaved)) && Map.null (I.frontier (active internalSaved))
  case bounded of
    I.Finished (I.Solved actions) n -> do
      end <- replay def board actions
      check "Shortening retention stops with a valid incumbent and rolls back the oversized expansion" $
        won def end && n == 26 && I.retainedEntries (I.solverStats boundedSolver) <= cost
    _ -> die "FAILED: Shortening retention did not return its incumbent"
  let middleActions = take 8 after
  middle <- replay def board middleActions
  case S.solve 1000 def middle of
    S.Solved actions -> do
      end <- replay def middle actions
      check "A fresh search from the endgame's intermediate board wins" (won def end)
    _ -> die "FAILED: Intermediate endgame did not solve"

shortestCache :: IO ()
shortestCache = do
  let (def, board) = shortFixture
      initial = internal def board
  long <- case I.solve 25 def board of I.Solved as -> pure as; _ -> die "Missing long cache fixture"
  short <- case I.solve 1000 def board of I.Solved as -> pure as; _ -> die "Missing short cache fixture"
  let (_, longDone) = I.complete (I.Solved long) initial
      shortened = I.saveProof board (active longDone) (I.Solved short) longDone
      protected = I.saveProof board (active shortened) (I.Solved long) shortened
      (refreshed, _) = I.advance 0 protected
  check "Cache retains shorter proofs and refreshes an already finished search" $
    (Map.lookup board (I.cache protected) >>= I.proven) == Just (I.Solved short) &&
    refreshed == I.Finished (I.Solved short) 0
  let (known, reused) = I.advance 0 (I.selectBoard board shortened)
  check "Known exact-root solutions need no further expansions" $
    known == I.Finished (I.Solved short) 0 &&
    I.transitionGenerations (I.solverStats reused) == I.transitionGenerations (I.solverStats shortened)
  boards <- maybe (die "Invalid cached suffix fixture") pure (I.checkedSolution initial short)
  forM_ (zip [0 ..] boards) $ \(i, middle) ->
    check "Final proofs include remaining actions for every actual intermediate board" $
      (Map.lookup middle (I.cache protected) >>= I.proven) == Just (I.Solved (drop i short))
  -- Equal length alternatives use distinct interchangeable empty foundations.
  let tieDef = klondike {goal = Clear Tableau}
      tieBoard = Map.fromList [(t 1, [up Ace Spades]), (f 1, []), (f 2, [])]
      tieStart = internal tieDef tieBoard
      first = [Move 1 (t 1) (f 1)]
      second = [Move 1 (t 1) (f 2)]
      firstSaved = I.saveProof tieBoard (active tieStart) (I.Solved first) tieStart
      secondSaved = I.saveProof tieBoard (active firstSaved) (I.Solved second) firstSaved
  check "Equal-length proofs retain the existing deterministic solution" $
    (Map.lookup tieBoard (I.cache secondSaved) >>= I.proven) == Just (I.Solved first)
  -- A cached suffix found below the root still enters the shortening phase.
  middle <- replay def board (take 1 long)
  let seededCache = I.saveProof middle (active initial) (I.Solved (drop 1 long)) initial
      (joined, joinedSolver) = I.advance 1 seededCache
  check "Joining a cached suffix below the root defers reporting until shortening" $
    joined == I.Searching 1 && maybe False (const True) (I.shortening (active joinedSolver))
