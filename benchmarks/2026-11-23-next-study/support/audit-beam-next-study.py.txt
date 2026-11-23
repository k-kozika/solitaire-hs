#!/usr/bin/env python3
"""Audit recorded source/binary identity, trial uniqueness and work invariants."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STUDY = ROOT / "benchmarks/2026-11-23-next-study"


def digest(path: Path) -> str:
    """Return a content hash for a concrete artifact."""
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    """Check all finished suites; leave incomplete suites clearly marked."""
    sources = {}
    for name, manifest_name in [
        ("baseline", "baseline-manifest.json"),
        ("experiment", "experiment-manifest.json"),
        ("key-plan-source", "key-plan-manifest.json"),
    ]:
        manifest = json.loads((STUDY / manifest_name).read_text())
        mismatches = [
            relative
            for relative, expected in manifest.items()
            if digest(STUDY / name / relative) != expected
        ]
        assert not mismatches, (name, mismatches)
        sources[name] = {"files": len(manifest), "mismatches": mismatches}
    suites = []
    checked_binaries = {}
    for metadata_path in sorted(STUDY.glob("*/metadata.json")):
        output = metadata_path.parent
        if output.name == "startup-pilot":
            continue
        metadata = json.loads(metadata_path.read_text())
        results_path = output / "results.jsonl"
        if not results_path.exists():
            continue
        rows = [json.loads(line) for line in results_path.read_text().splitlines()]
        unique = {(r["variant"], r["game"], r["seed"], r["repeat"]) for r in rows}
        assert len(unique) == len(rows), output
        for variant, binary in metadata["binaries"].items():
            path = Path(binary["path"])
            if str(path) not in checked_binaries:
                actual = digest(path)
                assert actual == binary["sha256"], (output, variant)
                checked_binaries[str(path)] = actual
        assert (
            digest(STUDY / "experiment-manifest.json")
            == metadata["source_manifest_sha256"]
        ), output
        if "key_source_manifest_sha256" in metadata:
            assert (
                digest(STUDY / "key-plan-manifest.json")
                == metadata["key_source_manifest_sha256"]
            ), output
        for row in rows:
            assert row["status"] != "Error", (output, row)
            if row["returncode"] == 0:
                assert (
                    row["expansions"] == row["branch_expansions"] + row["closure_scans"]
                ), (output, row)
                assert row["expansions"] <= metadata["work"], (output, row)
                assert row["peak_reserve"] <= 4096, (output, row)
                assert row["avoided_closure_scans"] <= row["closure_scans"], (
                    output,
                    row,
                )
                if row["status"] == "Victory":
                    assert (
                        row["solution"].count("Move ") + row["solution"].count("Draw")
                        == row["actions"]
                    )
        completed = output / "completed.json"
        if completed.exists():
            assert json.loads(completed.read_text())["trials"] == len(rows), output
        suites.append(
            {
                "suite": output.name,
                "trials": len(rows),
                "complete": completed.exists(),
                "successful_replays": sum(r["status"] == "Victory" for r in rows),
                "timeouts": sum(r["status"] == "Timeout" for r in rows),
                "heap_limits": sum(r["status"] == "HeapLimit" for r in rows),
            }
        )
    report = {
        "sources": sources,
        "binaries_verified": len(checked_binaries),
        "suites": suites,
    }
    (STUDY / "audit.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
