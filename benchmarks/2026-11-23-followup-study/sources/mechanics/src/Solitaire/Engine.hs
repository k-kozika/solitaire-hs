module Solitaire.Engine
  ( Suit(..), Rank(..), Card(..), Entry(..), Face(..)
  , Group(..), Pile(..), Board
  , Relation(..), RankOrder(..), Sequence(..), Placement(..), MoveLimit(..)
  , PileSelector(..), Transfer(..), StockRule(..), Automatic(..), Goal(..), Definition(..), Action(..)
  , TransitionPlan, compileTransitions, plannedTransitions, plannedApply
  , newGame, applyAction, legalActions, legalTransitions, won, goalProgress, pileCards, pilesIn
  , deckSize, sequencePrefix, follows, fitsPlacement
  ) where

import Control.Monad (foldM, unless)
import Data.Bits (shiftR, xor)
import Data.List (find)
import qualified Data.List as List (foldl')
import qualified Data.Map.Strict as Map
import Data.Word (Word64)

data Suit = Clubs | Diamonds | Hearts | Spades
  deriving (Eq, Ord, Enum, Bounded, Show)

data Rank = Ace | Two | Three | Four | Five | Six | Seven
          | Eight | Nine | Ten | Jack | Queen | King
  deriving (Eq, Ord, Enum, Bounded, Show)

data Card = Card { rank :: Rank, suit :: Suit }
  deriving (Eq, Ord, Show)

data Face = Down | Up deriving (Eq, Ord, Show)
data Entry = Entry Face Card deriving (Eq, Ord, Show)

data Group = Stock | Waste | Tableau | Foundation | Cell
  deriving (Eq, Ord, Show)
data Pile = Pile Group Int deriving (Eq, Ord, Show)

-- The head is the exposed end of a pile, including the next stock card.
type Board = Map.Map Pile [Entry]

data Relation = AnySuit | SameSuit | AlternatingColors deriving (Eq, Show)
data RankOrder = Linear | Cyclic deriving (Eq, Show)
data Sequence = Descending Relation RankOrder | Ascending Relation RankOrder deriving (Eq, Show)
data Placement = EmptyOnly | Build Sequence (Maybe Rank) | StopAt Rank Placement deriving (Eq, Show)

data MoveLimit = Single | AnyFaceUp | Run Sequence | ByVacancies Sequence Group Group
  deriving (Eq, Show)

data PileSelector = GroupPiles Group | ExactPile Pile deriving (Eq, Show)
data Transfer = Transfer PileSelector PileSelector MoveLimit Placement deriving (Eq, Show)

data StockRule
  = NoStock
  | DrawTo Pile Pile Int Bool
  | DealAcross Pile Group Bool
  deriving (Eq, Show)

data Automatic
  = RevealTop Group
  | CollectRun Group Group Sequence Int Bool
  deriving (Eq, Show)

data Goal = CollectAll Group | Clear Group deriving (Eq, Show)

data Definition = Definition
  { gameName :: String
  , deckSuits :: [Suit]
  , layout :: [(Group, Int)]
  , fixedCards :: [(Pile, Entry)]
  , initialDeal :: [(Pile, Face)]
  , reservePile :: Maybe Pile
  , transfers :: [Transfer]
  , stockRule :: StockRule
  , automatic :: [Automatic]
  , goal :: Goal
  } deriving (Eq, Show)

data Action = Move Int Pile Pile | Draw deriving (Eq, Show)

deck :: Definition -> [Card]
deck def = [Card r s | s <- deckSuits def, r <- [minBound .. maxBound]]

deckSize :: Definition -> Int
deckSize def = length (deckSuits def) *
  (fromEnum (maxBound :: Rank) - fromEnum (minBound :: Rank) + 1)

newGame :: Definition -> Word64 -> Either String Board
newGame def seed = do
  let board = Map.fromList
        [(Pile group number, []) | (group, count) <- layout def, number <- [1 .. count]]
      present group = not (null (pilesIn group board))
      exists pile = Map.member pile board
      validSelector (GroupPiles group) = present group
      validSelector (ExactPile pile) = exists pile
      validTransfer (Transfer from to limit _) =
        all validSelector [from, to] && case limit of
          ByVacancies _ cells columns -> cells /= columns && all present [cells, columns]
          _ -> True
      validAutomatic (RevealTop group) = present group
      validAutomatic (CollectRun from to _ count _) =
        from /= to && count > 0 && all present [from, to]
      validStock = case stockRule def of
        NoStock -> True
        DrawTo stock waste count _ -> stock /= waste && count > 0 && all exists [stock, waste]
        DealAcross stock group _ -> exists stock && present group && pileGroup stock /= group
      validGoal = case goal def of
        CollectAll group -> present group
        Clear group -> present group
  unless (not (null (deckSuits def))) (Left "The deck is empty.")
  unless (all ((> 0) . snd) (layout def) && Map.size board == sum (map snd (layout def)))
    (Left "Each pile group needs one positive count.")
  unless validGoal (Left "The goal group is missing.")
  unless (all validTransfer (transfers def) && all validAutomatic (automatic def) && validStock)
    (Left "A rule has an invalid pile, group, or card count.")
  (fixed, rest) <- foldM placeFixed (board, deck def) (fixedCards def)
  let (dealt, remaining) = splitAt (length (initialDeal def)) (shuffle seed rest)
  unless (length dealt == length (initialDeal def)) (Left "The initial deal exceeds the deck.")
  initialized <- foldM dealOne fixed (zip (initialDeal def) dealt)
  settle (automatic def) <$> case reservePile def of
    Just reserve -> do
      unless (Map.member reserve board) (Left "The reserve pile is missing.")
      pure (push reserve (map (Entry Down) remaining) initialized)
    Nothing -> do
      unless (null remaining) (Left "The definition leaves cards without a pile.")
      pure initialized
  where
    placeFixed (board, remaining) (pile, entry@(Entry _ card)) = do
      unless (Map.member pile board) (Left "A fixed card refers to a missing pile.")
      case break (== card) remaining of
        (before, _ : after) -> Right (push pile [entry] board, before ++ after)
        _ -> Left "A fixed card is unavailable in the deck."
    dealOne board ((pile, face), card) = do
      unless (Map.member pile board) (Left "The initial deal refers to a missing pile.")
      pure (push pile [Entry face card] board)

shuffle :: Word64 -> [a] -> [a]
shuffle _ [] = []
shuffle seed items = case splitAt index items of
  (before, chosen : after) -> chosen : shuffle next (before ++ after)
  _ -> items
  where
    -- SplitMix64 output mixer with an incrementing state.
    next = seed + 0x9e3779b97f4a7c15
    a = (next `xor` (next `shiftR` 30)) * 0xbf58476d1ce4e5b9
    b = (a `xor` (a `shiftR` 27)) * 0x94d049bb133111eb
    index = fromIntegral ((b `xor` (b `shiftR` 31)) `mod` fromIntegral (length items))

pileCards :: Board -> Pile -> [Entry]
pileCards board pile = Map.findWithDefault [] pile board

pilesIn :: Group -> Board -> [Pile]
pilesIn group = filter ((== group) . pileGroup) . Map.keys

pileGroup :: Pile -> Group
pileGroup (Pile group _) = group

matches :: PileSelector -> Pile -> Bool
matches (GroupPiles group) pile = pileGroup pile == group
matches (ExactPile expected) pile = pile == expected

push :: Pile -> [Entry] -> Board -> Board
push pile entries = Map.adjust (entries ++) pile

applyAction :: Definition -> Board -> Action -> Either String Board
applyAction def board = applyActionWithVacancies def (countVacancies board) board

-- Share these counts across all candidates when enumerating a board.
applyActionWithVacancies :: Definition -> Map.Map Group Int -> Board -> Action -> Either String Board
applyActionWithVacancies def vacancies board action = settle (automatic def) <$> case action of
  Draw -> applyStock (stockRule def) board
  Move count source target -> applyMove vacancies (transfers def) board count source target

applyMove :: Map.Map Group Int -> [Transfer] -> Board -> Int -> Pile -> Pile -> Either String Board
applyMove vacancies rules board count source target = do
  unless (source /= target && all (`Map.member` board) [source, target])
    (Left "Choose two different piles on this board.")
  unless (count > 0 && length selected == count) (Left "Invalid number of cards.")
  cards <- traverse visible selected
  let stack = reverse cards
      matching = matchingRoutes rules source target
      movable = filter (\(limit, _) -> fitsLimit vacancies limit board source target stack) matching
  unless (not (null matching)) (Left "This route is unavailable.")
  unless (not (null movable)) (Left "This stack cannot be moved together.")
  case stack of
    bottom : _ -> do
      unless (any (\(_, placement) -> fitsPlacement placement bottom (pileCards board target)) movable)
        (Left "These cards do not fit the destination.")
      pure (moveSelected source target selected remaining board)
    [] -> Left "Choose at least one card."
  where
    (selected, remaining) = splitAt count (pileCards board source)
    visible (Entry Up card) = Right card
    visible (Entry Down _) = Left "Face-down cards cannot be moved."

matchingRoutes :: [Transfer] -> Pile -> Pile -> [(MoveLimit, Placement)]
matchingRoutes rules source target =
  [(limit, placement) | Transfer from to limit placement <- rules,
                       matches from source, matches to target]

-- Both validated actions and generated moves commit the same pile update.
moveSelected :: Pile -> Pile -> [Entry] -> [Entry] -> Board -> Board
moveSelected source target selected remaining board =
  push target selected (Map.insert source remaining board)

countVacancies :: Board -> Map.Map Group Int
countVacancies = Map.foldlWithKey' count Map.empty
  where
    count counts (Pile group _) [] = Map.insertWith (+) group 1 counts
    count counts _ _ = counts

moveCapacity :: Map.Map Group Int -> Board -> Pile -> Pile -> Group -> Group -> Integer
moveCapacity vacancies board source target cells columns =
  (1 + toInteger (vacant cells)) * 2 ^ vacant columns
  where
    vacant group = Map.findWithDefault 0 group vacancies - excluded source group - excluded target group
    excluded pile group = fromEnum (pileGroup pile == group && null (pileCards board pile))

fitsLimit :: Map.Map Group Int -> MoveLimit -> Board -> Pile -> Pile -> [Card] -> Bool
fitsLimit _ Single _ _ _ cards = length cards == 1
fitsLimit _ AnyFaceUp _ _ _ _ = True
fitsLimit _ (Run order) _ _ _ cards = ordered order cards
fitsLimit vacancies (ByVacancies order cells columns) board source target cards =
  ordered order cards &&
  toInteger (length cards) <= moveCapacity vacancies board source target cells columns

-- Cards here are in exposed-first order, the reverse of a build sequence.
runLength :: Sequence -> [Card] -> Int
runLength _ [] = 0
runLength order (top : rest) =
  1 + length (takeWhile id (zipWith (follows order) rest (top : rest)))

-- | Maximal exposed prefix that can move as one run of the supplied sequence.
sequencePrefix :: Sequence -> [Entry] -> ([Entry], [Entry])
sequencePrefix order (entry@(Entry Up card) : rest) =
  let (prefix, suffix) = more card rest in (entry : prefix, suffix)
  where
    more previous (next@(Entry Up current) : remaining)
      | follows order current previous =
          let (prefix, suffix) = more current remaining in (next : prefix, suffix)
    more _ remaining = ([], remaining)
sequencePrefix _ entries = ([], entries)

fitsPlacement :: Placement -> Card -> [Entry] -> Bool
fitsPlacement EmptyOnly _ entries = null entries
fitsPlacement (StopAt terminal placement) card entries = case entries of
  Entry _ top : _ | rank top == terminal -> False
  _ -> fitsPlacement placement card entries
fitsPlacement (Build _ required) card [] = maybe True (== rank card) required
fitsPlacement (Build order _) card (Entry Up previous : _) = follows order previous card
fitsPlacement (Build _ _) _ (Entry Down _ : _) = False

ordered :: Sequence -> [Card] -> Bool
ordered order cards = and (zipWith (follows order) cards (drop 1 cards))

follows :: Sequence -> Card -> Card -> Bool
follows order previous next = case order of
  Descending relation rankOrder -> adjacent rankOrder (-1) && suitsMatch relation
  Ascending relation rankOrder -> adjacent rankOrder 1 && suitsMatch relation
  where
    difference = fromEnum (rank next) - fromEnum (rank previous)
    adjacent Linear step = difference == step
    adjacent Cyclic step = difference `mod` rankCount == step `mod` rankCount
    rankCount = fromEnum (maxBound :: Rank) - fromEnum (minBound :: Rank) + 1
    suitsMatch AnySuit = True
    suitsMatch SameSuit = suit previous == suit next
    suitsMatch AlternatingColors = red (suit previous) /= red (suit next)
    red s = s == Hearts || s == Diamonds

applyStock :: StockRule -> Board -> Either String Board
applyStock NoStock _ = Left "This game has no stock."
applyStock (DrawTo stock waste count recycle) board = do
  unless (stock /= waste && count > 0 && all (`Map.member` board) [stock, waste])
    (Left "Invalid stock rule.")
  case splitAt count (pileCards board stock) of
    ([], _) | recycle && not (null wasteCards) ->
      Right (Map.insert waste [] (Map.insert stock (map (faceAs Down) (reverse wasteCards)) board))
    ([], _) -> Left "There are no cards to draw."
    (picked, rest) ->
      Right (push waste (map (faceAs Up) (reverse picked)) (Map.insert stock rest board))
  where
    wasteCards = pileCards board waste
applyStock (DealAcross stock group requireFilled) board = do
  unless (Map.member stock board && stock `notElem` targets && not (null targets))
    (Left "Invalid stock rule.")
  unless (not requireFilled || all (not . null . pileCards board) targets)
    (Left "Fill every column before dealing from stock.")
  unless (length picked == length targets) (Left "There are no full rows left to deal.")
  pure (List.foldl' dealOne (Map.insert stock rest board) (zip targets picked))
  where
    targets = pilesIn group board
    (picked, rest) = splitAt (length targets) (pileCards board stock)
    dealOne current (target, entry) = push target [faceAs Up entry] current

faceAs :: Face -> Entry -> Entry
faceAs face (Entry _ card) = Entry face card

-- Each collection fills an empty pile, so one pass per rule terminates.
settle :: [Automatic] -> Board -> Board
settle rules board = List.foldl' (flip perform) board rules
  where
    perform (RevealTop group) current =
      List.foldl' (flip (Map.adjust reveal)) current (pilesIn group current)
    perform (CollectRun source target order count expose) current =
      List.foldl' collect current (pilesIn source current)
      where
        collect state pile =
          case (splitAt count (pileCards state pile), find (null . pileCards state) (pilesIn target state)) of
            ((entries, remaining), Just destination)
              | count > 0 && length entries == count
              , Just cards <- traverse faceUp entries
              , ordered order (reverse cards) ->
                let rest = if expose then reveal remaining else remaining
                in collect (push destination entries (Map.insert pile rest state)) pile
            _ -> state
    faceUp (Entry Up card) = Just card
    faceUp (Entry Down _) = Nothing
    reveal (entry : rest) = faceAs Up entry : rest
    reveal [] = []

legalActions :: Definition -> Board -> [Action]
legalActions def board = map fst (legalTransitions def board)

legalTransitions :: Definition -> Board -> [(Action, Board)]
legalTransitions def board = plannedTransitions (compileTransitions def board) board

-- | Routes compiled from the actual pile set, including partial boards and
-- sparse pile IDs. Reuse a plan only with boards having that same pile set.
-- Engine actions preserve the set, so a search can compile its plan once.
data TransitionPlan = TransitionPlan Definition (Map.Map (Pile, Pile) [(MoveLimit, Placement)]) [AutomaticPlan] [(Pile, [(Pile, [(MoveLimit, Placement)])])]

compileTransitions :: Definition -> Board -> TransitionPlan
compileTransitions def root = TransitionPlan def routeMap (compileAutomatic def root)
  [(source, [(target, matching)
    | target <- piles, source /= target
    , let matching = matchingRoutes (transfers def) source target
    , not (null matching)]) | source <- piles]
  where
    piles = Map.keys root
    routeMap = Map.fromList [((source, target), matching)
      | source <- piles, target <- piles, source /= target
      , let matching = matchingRoutes (transfers def) source target
      , not (null matching)]

-- | Enumerate Draw first, then source, target and ascending move count, exactly
-- as 'legalTransitions'. Bounds prove visibility, sequence and capacity;
-- placement is checked against the same route that admits the move count.
plannedTransitions :: TransitionPlan -> Board -> [(Action, Board)]
plannedTransitions (TransitionPlan def _ auto routes) board = draw ++ moves
  where
    vacancies = countVacancies board
    draw = [(Draw, settlePlan auto next) | Right next <- [applyStock (stockRule def) board]]
    moves =
      [(Move count source target, settlePlan auto
          (moveSelected source target selected remaining board))
      | (source, targets) <- routes
      , let entries = pileCards board source
            visible = [card | Entry Up card <- takeWhile exposed entries]
            visibleCount = length visible
            bound Single = 1
            bound AnyFaceUp = visibleCount
            bound (Run order) = runLength order visible
            bound (ByVacancies order _ _) = runLength order visible
            -- Reuse each route's bound across its candidate move counts.
            sourceBounds = [(target, [(limit, placement, bound limit)
              | (limit, placement) <- matching]) | (target, matching) <- targets]
      , visibleCount > 0
      , (target, matching) <- sourceBounds
      , let effective (ByVacancies _ cells columns, _, n) = fromInteger
              (min (toInteger n) (moveCapacity vacancies board source target cells columns))
            effective (_, _, n) = n
            permitted = [(effective route, placement) | route@(_, placement, _) <- matching]
            maxCount = maximum (0 : map fst permitted)
      , (count, bottom) <- zip [1 .. maxCount] visible
      , any (\(capacity, placement) -> count <= capacity &&
          fitsPlacement placement bottom (pileCards board target)) permitted
      , let (selected, remaining) = splitAt count entries]
    exposed (Entry face _) = face == Up

won :: Definition -> Board -> Bool
won def board = case goal def of
  CollectAll group -> groupSize group board == deckSize def
  Clear group -> groupSize group board == 0

-- Higher is better; drawing from stock does not advance a Clear goal.
goalProgress :: Definition -> Board -> Int
goalProgress def board = case goal def of
  CollectAll group -> groupSize group board
  Clear group -> deckSize def - groupSize group board

groupSize :: Group -> Board -> Int
groupSize group board = sum (map (length . pileCards board) (pilesIn group board))


-- Preserve the rule order, pile order, and repeated collection within a pile.
data AutomaticPlan = RevealPlan [Pile] | CollectPlan [Pile] [Pile] Sequence Int Bool

compileAutomatic :: Definition -> Board -> [AutomaticPlan]
compileAutomatic def root = map prepare (automatic def)
  where
    prepare (RevealTop group) = RevealPlan (pilesIn group root)
    prepare (CollectRun source target order count expose) =
      CollectPlan (pilesIn source root) (pilesIn target root) order count expose

settlePlan :: [AutomaticPlan] -> Board -> Board
settlePlan rules board = List.foldl' (flip perform) board rules
  where
    perform (RevealPlan sources) current =
      List.foldl' (flip (Map.adjust reveal)) current sources
    perform (CollectPlan sources targets order count expose) current =
      List.foldl' collect current sources
      where
        collect state pile =
          case (splitAt count (pileCards state pile), find (null . pileCards state) targets) of
            ((entries, remaining), Just destination)
              | count > 0 && length entries == count
              , Just cards <- traverse faceUp entries
              , ordered order (reverse cards) ->
                let rest = if expose then reveal remaining else remaining
                in collect (push destination entries (Map.insert pile rest state)) pile
            _ -> state
    faceUp (Entry Up card) = Just card
    faceUp (Entry Down _) = Nothing
    reveal (entry : rest) = faceAs Up entry : rest
    reveal [] = []


-- Partially applying this function shares vacancies across a board's joins.
plannedApply :: TransitionPlan -> Board -> (Action -> Either String Board)
plannedApply (TransitionPlan def routes auto _) board = apply
  where
    vacancies = countVacancies board
    apply Draw = settlePlan auto <$> applyStock (stockRule def) board
    apply (Move count source target) = do
      unless (source /= target && all (`Map.member` board) [source, target])
        (Left "Choose two different piles on this board.")
      let (selected, remaining) = splitAt count (pileCards board source)
          matching = Map.findWithDefault [] (source, target) routes
      unless (count > 0 && length selected == count) (Left "Invalid number of cards.")
      cards <- traverse visible selected
      let stack = reverse cards
          movable = filter (\(limit, _) -> fitsLimit vacancies limit board source target stack) matching
      unless (not (null matching)) (Left "This route is unavailable.")
      unless (not (null movable)) (Left "This stack cannot be moved together.")
      case stack of
        bottom : _ -> do
          unless (any (\(_, placement) -> fitsPlacement placement bottom (pileCards board target)) movable)
            (Left "These cards do not fit the destination.")
          pure (settlePlan auto (moveSelected source target selected remaining board))
        [] -> Left "Choose at least one card."
    visible (Entry Up card) = Right card
    visible (Entry Down _) = Left "Face-down cards cannot be moved."
