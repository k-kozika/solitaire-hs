module Solitaire.Solver
  ( SearchResult(..), SearchProgress(..), Solver, SolverLimits(..)
  , defaultSolverLimits, SolverStats(..), solverStats
  , newSolver, selectBoard, advance, solve
  ) where

import Solitaire.Solver.Internal
