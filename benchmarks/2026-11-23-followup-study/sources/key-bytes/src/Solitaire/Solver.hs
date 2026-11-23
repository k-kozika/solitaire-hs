module Solitaire.Solver
  ( SearchResult(..), SearchProgress(..), Solver, SolverLimits(..)
  , defaultSolverLimits, SolverStats(..), solverStats
  , newSolver, selectBoard, advance, solve
  , BeamLimits(..), defaultBeamLimits, BeamPolicy(..), BeamStop(..), BeamResult(..)
  , searchBeam, searchBeamWith
  ) where

import Solitaire.Solver.Internal
import Solitaire.Solver.Beam
