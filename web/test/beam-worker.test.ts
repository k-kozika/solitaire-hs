import { expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { AnalysisRunner } from "../src/analysis-runner";
import type { SearchMessage } from "../src/analysis";
import * as api from "../src/generated/solitaire/solitaire.js";
import reference from "./fixtures/beam-reference.json";

function unwrap<T>(result: { Left: string } | { Right: T }): T {
  if ("Left" in result) throw new Error(result.Left);
  return result.Right;
}

function showAction(action: api.Action): string {
  if (action.$tag === "Draw") return "Draw";
  const [count, source, target] = action.contents;
  const pile = (value: api.Pile) => `(Pile ${value.contents[0]} ${value.contents[1]})`;
  return `Move ${count} ${pile(source)} ${pile(target)}`;
}

// Frozen before the Wasm integration: two held-out seeds per game, all using
// the same policy/limits. Exercise the actual worker runner with the real Wasm
// API and only replace its timer, keeping this deterministic in Bun.
for (const sample of reference.cases) {
  test(`Wasm worker matches native beam: ${sample.game} ${sample.seed}`, () => {
    let pending: (() => void) | undefined;
    let latest: SearchMessage | undefined;
    let ticks = 0;
    const runner = new AnalysisRunner(api, message => { latest = message; },
      callback => { pending = callback; return 1 as ReturnType<typeof setTimeout>; },
      () => { pending = undefined; }, () => 0);
    let board = unwrap(api.newGame(sample.game, BigInt(sample.seed)));
    try {
      runner.receive({ type: "select", dealId: 1, revision: 0, gameId: sample.game, board });
      while (pending) {
        const next = pending;
        pending = undefined;
        next();
        if (++ticks > 16000) throw new Error("Worker failed to finish within its work limit");
      }
      if (latest?.type !== "progress") throw new Error(JSON.stringify(latest));
      expect(latest.progress.$tag).toBe("Finished");
      if (latest.progress.$tag !== "Finished") throw new Error("Missing terminal result");
      const [result, work] = latest.progress.contents;
      expect(work).toBe(sample.work);
      expect(result.$tag).toBe(sample.status);
      if (result.$tag === "Solved") {
        expect(result.contents).toHaveLength(sample.actions);
        const shown = `[${result.contents.map(showAction).join(",")}]`;
        expect(createHash("sha256").update(shown).digest("hex")).toBe(sample.solution_sha256!);
        for (const action of result.contents) board = unwrap(api.applyAction(sample.game, board, action));
        expect(unwrap(api.won(sample.game, board))).toBe(true);
      }
    } finally {
      runner.receive({ type: "reset" });
    }
  }, 120000);
}

test("Wasm Undo roots resume while retained and restart after whole-root eviction", () => {
  const boards = Array.from({ length: 9 }, (_, i) => unwrap(api.newGame("klondike", BigInt(100 + i))));
  let solver = api.createSolver("klondike", boards[0]);
  const probe = (value: api.Solver) => {
    const step = api.advanceSolver(0, value);
    try { return api.stepProgress(step); }
    finally { step.dispose(); }
  };
  try {
    const step = api.advanceSolver(32, solver);
    try {
      expect(api.stepProgress(step)).toEqual(api.Searching(32));
      const next = api.stepSolver(step);
      solver.dispose();
      solver = next;
    } finally { step.dispose(); }
    for (const board of boards.slice(1, 8)) {
      const next = api.selectSolverBoard(board, solver);
      solver.dispose();
      solver = next;
    }
    const retained = api.selectSolverBoard(boards[0], solver);
    try { expect(probe(retained)).toEqual(api.Searching(32)); }
    finally { retained.dispose(); }
    const ninth = api.selectSolverBoard(boards[8], solver);
    solver.dispose();
    solver = ninth;
    const evicted = api.selectSolverBoard(boards[0], solver);
    try { expect(probe(evicted)).toEqual(api.Searching(0)); }
    finally { evicted.dispose(); }
  } finally { solver.dispose(); }
});
