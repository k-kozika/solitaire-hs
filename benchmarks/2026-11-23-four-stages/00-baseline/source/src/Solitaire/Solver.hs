module Solitaire.Solver
  ( SearchResult(..), SearchProgress(..), Solver, SolverLimits(..)
  , defaultSolverLimits, SolverStats(..), solverStats
  , newSolver, selectBoard, advance, solve
  , BeamLimits(..), defaultBeamLimits, BeamStop(..), BeamResult(..), searchBeam
  ) where

import Solitaire.Solver.Internal
import Solitaire.Solver.Beam
