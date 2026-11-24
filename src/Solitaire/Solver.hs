module Solitaire.Solver
  ( SearchResult(..), SearchProgress(..), Solver, SolverLimits(..)
  , defaultSolverLimits, SolverStats(..), solverStats
  , newSolver, selectBoard, advance, solve
  , BeamLimits(..), defaultBeamLimits, BeamPolicy(..), BeamStop(..), BeamResult(..)
  , searchBeam, searchBeamWith
  , BeamSearch, BeamProgress(..), newBeamSearch, newBeamSearchWith, advanceBeamSearch
  ) where

import Solitaire.Solver.Internal
import Solitaire.Solver.Beam
