{-# LANGUAGE CPP #-}
-- | Compile search features from rule data and the actual starting pile set.
-- No game catalog, game name, column count or preset-specific sequence is used.
module Solitaire.Solver.Rules
  ( SearchRules, compileRules, ruleDefinition, rulePhase, ruleKey, ruleScore
  , ruleJoins, ruleProfile, heuristicCost, ruleExactKey, ruleHasClosure
  ) where

import qualified Data.ByteString as Bytes
import qualified Data.List as List
import qualified Data.Map.Strict as Map
import Data.Word (Word8)
import Solitaire.Engine
import qualified Solitaire.Solver.Internal as I

data SearchRules = SearchRules
  { ruleDefinition :: Definition
  , workingPiles :: [Pile]
  , collectionPatterns :: [(Group, Sequence)]
  , closurePatterns :: [([Pile], Sequence)]
  , preferredOrders :: [(Pile, [Sequence])]
  , buildingOrders :: [(Pile, [Sequence])]
  , keyPiles :: [Pile]
  , fixedStock :: Maybe (Pile, Int)
  , ordinarySymmetry :: [Group]
  , drainedSymmetry :: [Group]
  , goalRoutes :: [(Pile, Pile, Placement)]
  , bufferPiles :: [Pile]
  , vacancyWeights :: [(Pile, Int)]
  , capacityGroups :: [(Group, Group)]
  }

compileRules :: Definition -> Board -> SearchRules
compileRules def root = SearchRules def working patterns
  [(pilesIn g root, order) | (g, order) <- patterns] preferred building keys stock
  (I.interchangeable simplified) (I.interchangeable simplified {stockRule = NoStock}) routes buffers vacancyPairs capacityPairs
  where
    allPiles = Map.keys root
    group (Pile g _) = g
    selects (ExactPile p) q = p == q
    selects (GroupPiles g) p = group p == g
    touches g selector = any (selects selector) (pilesIn g root)
    patterns = List.nub [(from, order) | CollectRun from _ order _ _ <- automatic def]
    sources = [p | p <- allPiles,
      any (\(Transfer from _ _ _) -> selects from p) (transfers def)
      || group p `elem` map fst patterns]
    working = [p | p <- sources, case goal def of
      CollectAll g -> group p /= g
      Clear _ -> True]
    orders (Run order) = [order]
    orders (ByVacancies order _ _) = [order]
    orders _ = []
    builds (Build order _) = [order]
    builds (StopAt _ placement) = builds placement
    builds EmptyOnly = []
    preferred = [(p, List.nub (case [order | (g, order) <- patterns, g == group p] of
      [] -> concat [orders limit | Transfer from _ limit _ <- transfers def, selects from p]
      found -> found)) | p <- working]
    building = [(p, List.nub (concat [builds placement
      | Transfer _ to _ placement <- transfers def, selects to p])) | p <- working]
    stockTouches g = case stockRule def of
      NoStock -> False
      DrawTo from to _ _ -> any ((== g) . group) [from, to]
      DealAcross from to _ -> group from == g || to == g
    -- Only unreachable, uniformly filled automatic sinks may be omitted.
    -- Their filled count is determined by conserved cards outside the sink.
    terminal g = case [n | CollectRun _ to _ n _ <- automatic def, to == g] of
      [] -> False
      n : ns -> n > 0 && all (== n) ns &&
        n * length (pilesIn g root) >= sum (map length (Map.elems root)) &&
        all (\p -> null (pileCards root p) || length (pileCards root p) == n) (pilesIn g root) &&
        not (any (\(Transfer from to _ _) -> touches g from || touches g to) (transfers def)) &&
        not (stockTouches g) && not (any (\rule -> case rule of
          CollectRun from _ _ _ _ -> from == g
          RevealTop from -> from == g) (automatic def))
    terminalGroups = case filter terminal (List.nub (map group allPiles)) of
      [g] -> [g]
      _ -> []
    simplified = def {automatic = [rule | rule <- automatic def, case rule of
      CollectRun _ to _ _ _ -> to `notElem` terminalGroups
      _ -> True]}
    unmentioned p = not (any (\(Transfer from to _ _) -> selects from p || selects to p) (transfers def)) &&
      not (any (\rule -> case rule of
        RevealTop g -> group p == g
        CollectRun from to _ _ _ -> group p `elem` [from, to]) (automatic def))
    stock = case stockRule def of
      DealAcross p g _ | let n = length (pilesIn g root), n > 0, unmentioned p -> Just (p, n)
      DrawTo p _ n False | n > 0, unmentioned p -> Just (p, n)
      _ -> Nothing
    keys = [p | p <- allPiles, group p `notElem` terminalGroups,
      Just p /= fmap fst stock]
    routes = [(source, target, placement)
      | CollectAll g <- [goal def], Transfer from to _ placement <- transfers def
      , source <- working, selects from source
      , target <- pilesIn g root, selects to target]

    cardTypes = List.nub [Card r s | s <- deckSuits def, r <- [minBound .. maxBound]]
    vacancyPairs = [(p, 250 * length [card | card <- cardTypes,
      any (\(Transfer _ to _ placement) -> selects to p && fitsPlacement placement card [])
        (transfers def)] `div` max 1 (length cardTypes)) | p <- working]
    capacityPairs = List.nub [(cells, columns)
      | Transfer _ _ (ByVacancies _ cells columns) _ <- transfers def]
    emptyOnly EmptyOnly = True
    emptyOnly (StopAt _ placement) = emptyOnly placement
    emptyOnly _ = False
    buffers = [p | p <- working, any (\(Transfer _ to _ placement) ->
      selects to p && emptyOnly placement) (transfers def)]

rulePhase :: SearchRules -> Board -> Int
rulePhase rules board = case fixedStock rules of
  Nothing -> 0
  Just (pile, count) -> let n = length (pileCards board pile) in
    if n == 0 then 0 else 1 + (n - 1) `div` count

ruleKey :: SearchRules -> Board -> Bytes.ByteString
ruleKey rules board = Bytes.pack (natural phase ++ concatMap (0 :) (Map.elems normalized))
  where
    phase = rulePhase rules board
    symmetric = case fixedStock rules of
      Just (pile, _) | null (pileCards board pile) -> drainedSymmetry rules
      _ -> ordinarySymmetry rules
    encoded = Map.fromList [(p, map encode (pileCards board p)) | p <- keyPiles rules]
    normalized = List.foldl' normalize encoded symmetric
    normalize piles g = let selected = [(p, entries) | (p@(Pile group _), entries) <- Map.toList piles, group == g]
      in List.foldl' (\acc (p, entries) -> Map.insert p entries acc) piles
           (zip (map fst selected) (List.sort (map snd selected)))
    suits = fromEnum (maxBound :: Suit) - fromEnum (minBound :: Suit) + 1
    cards = suits * (fromEnum (maxBound :: Rank) - fromEnum (minBound :: Rank) + 1)
    encode (Entry face (Card r s)) = fromIntegral
      (1 + fromEnum r * suits + fromEnum s + if face == Down then cards else 0) :: Word8
    -- Preserve one-byte small phases; escape larger values without collisions.
    natural n | n < 255 = [fromIntegral n]
              | otherwise = 255 : digits n ++ [0]
    digits 0 = []
    digits n = fromIntegral (1 + n `mod` 254) : digits (n `div` 254)

#ifdef JOIN_PRIORITY

ruleJoins :: SearchRules -> Board -> [(Int, Action, Board)]
ruleJoins rules board = take 1
  [(priority, action, next)
  | (priority, action) <- List.sortOn (negate . fst) proposals
  , Right next <- [applyAction (ruleDefinition rules) board action]]
  where
    proposals =
      [(count + 100 * fromEnum (covered rest), Move count source target)
      | (sources, order) <- closurePatterns rules
      , source <- sources
      , let (chunk, rest) = sequencePrefix order (pileCards board source)
      , Entry _ bottom : _ <- [reverse chunk]
      , let count = length chunk
      , target <- sources, source /= target
      , Entry Up parent : _ <- [pileCards board target]
      , follows order parent bottom]
    covered (Entry Down _ : _) = True
    covered _ = False
#else
ruleJoins :: SearchRules -> Board -> [(Int, Action, Board)]
ruleJoins rules board =
  [(count + 100 * fromEnum (covered rest), action, next)
  | (sources, order) <- closurePatterns rules
  , source <- sources
  , let (chunk, rest) = sequencePrefix order (pileCards board source)
  , Entry _ bottom : _ <- [reverse chunk]
  , let count = length chunk
  , target <- sources, source /= target
  , Entry Up parent : _ <- [pileCards board target]
  , follows order parent bottom
  , let action = Move count source target
  , Right next <- [applyAction (ruleDefinition rules) board action]]
  where
    covered (Entry Down _ : _) = True
    covered _ = False

#endif

adjacencies :: Board -> [(Pile, [Sequence])] -> Int
adjacencies board sequences = sum [length [()
  | (Entry Up a, Entry Up b) <- zip entries (drop 1 entries)
  , any (\order -> follows order b a) orders]
  | (p, orders) <- sequences, let entries = pileCards board p]

boardFeatures :: SearchRules -> Board -> (Int, Int, Int)
boardFeatures rules board = (goalProgress (ruleDefinition rules) board,
  sum [length [() | Entry Down _ <- pileCards board p] | p <- workingPiles rules],
  length [() | p <- workingPiles rules, null (pileCards board p)])

ruleScore :: SearchRules -> Board -> Int
ruleScore rules board = let (progress, hidden, vacant) = boardFeatures rules board in
  1000 * progress - 80 * hidden +
#ifdef SCORE_SPACE
    vacancyValue rules board +
#else
    250 * vacant +
#endif
    80 * adjacencies board (preferredOrders rules) + 3 * adjacencies board (buildingOrders rules)

-- A diversity descriptor, deliberately separate from exact state identity.
ruleProfile :: SearchRules -> Board -> (Int, Int, Int, Int, Int)
ruleProfile rules board = let (progress, hidden, vacant) = boardFeatures rules board in
  (progress, hidden, vacant, adjacencies board (preferredOrders rules),
    adjacencies board (buildingOrders rules))

heuristicCost :: SearchRules -> Board -> Int
heuristicCost rules board = 6 * (deckSize def - progress) + 4 * hidden - vacant + cost
  where
    def = ruleDefinition rules
    (progress, hidden, vacant) = boardFeatures rules board
    pairs = sum [length [() | (Entry Up _, Entry Up _) <- zip entries (drop 1 entries)]
      | p <- workingPiles rules, let entries = pileCards board p]
    blockers = sum [i | p <- workingPiles rules, (i, Entry _ card) <- zip [0 ..] (pileCards board p),
      any (\(source, target, placement) -> source == p &&
        fitsPlacement placement card (pileCards board target)) (goalRoutes rules)]
    cost | not (null (collectionPatterns rules)) =
             3 * (pairs - adjacencies board (preferredOrders rules))
         | otherwise = 2 * blockers + 3 * sum [length (pileCards board p) | p <- bufferPiles rules]


-- Exact, concrete pile order; never reuse action coordinates across symmetry.
ruleExactKey :: Board -> Bytes.ByteString
ruleExactKey board = Bytes.pack (concatMap ((0 :) . map encode) (Map.elems board))
  where
    encode (Entry face (Card r s)) = fromIntegral
      (1 + fromEnum r * 4 + fromEnum s + if face == Down then 52 else 0)

ruleHasClosure :: SearchRules -> Bool
ruleHasClosure = not . null . closurePatterns

vacancyValue :: SearchRules -> Board -> Int
vacancyValue rules board = sum [weight | (pile, weight) <- vacancyWeights rules,
  null (pileCards board pile)] + 80 * sum
  [integerLog (1 + vacant cells) + vacant columns | (cells, columns) <- capacityGroups rules]
  where
    vacant group = length [() | (Pile g _, entries) <- Map.toList board, g == group, null entries]
    integerLog :: Int -> Int
    integerLog n | n <= 1 = 0
                 | otherwise = 1 + integerLog (n `div` 2)
