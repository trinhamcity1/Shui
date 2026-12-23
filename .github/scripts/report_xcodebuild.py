"""Turns xcodebuild logs into GitHub annotations and a run summary.

Annotations are readable without opening the full log, but GitHub keeps only
ten of each level per step, so errors past the first few are grouped.

Usage: python3 report_xcodebuild.py <log-dir>
"""
import os
import re
import sys
from pathlib import Path

DIAGNOSTIC = re.compile(r"^(?P<file>/.+?):(?P<line>\d+):(?:(?P<col>\d+):)? (?P<level>error|warning): (?P<message>.*)$")
BARE_ERROR = re.compile(r"^(?:xcodebuild: |ld: )?(?:fatal )?error: .+|^ld: .+|^Undefined symbols.*")
TESTS = re.compile(r"Executed \d+ tests?, with .*")
MAX_SINGLE = 7
CHUNK = 3000


def escape(text, prop=False):
    text = text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    return text.replace(":", "%3A").replace(",", "%2C") if prop else text


def annotate(level, message, file=None, line=None, title=None):
    props = {"file": file, "line": line, "title": title}
    joined = ",".join(f"{k}={escape(str(v), True)}" for k, v in props.items() if v)
    print(f"::{level}{' ' + joined if joined else ''}::{escape(message)}")


def chunks(lines):
    batch, size = [], 0
    for text in lines:
        if batch and size + len(text) > CHUNK:
            yield "\n".join(batch)
            batch, size = [], 0
        batch.append(text[:CHUNK])
        size += len(text) + 1
    if batch:
        yield "\n".join(batch)


def main(log_dir):
    root = os.environ.get("GITHUB_WORKSPACE", os.getcwd()).rstrip("/") + "/"
    errors, warnings, notes = {}, {}, []
    logs = sorted(Path(log_dir).glob("*.log")) if Path(log_dir).is_dir() else []
    if not logs:
        annotate("error", "No xcodebuild log was written — the run failed before building.", title="iOS build")
    for log in logs:
        lines = log.read_text(errors="replace").splitlines()
        found = 0
        for text in lines:
            match = DIAGNOSTIC.match(text)
            if match:
                file = match["file"].removeprefix(root)
                key = (file, match["line"], match["message"])
                if match["level"] == "error":
                    errors.setdefault(key, log.stem)
                    found += 1
                elif file.startswith(("Shui/", "ShuiTests/")):
                    warnings.setdefault(key, log.stem)
            elif BARE_ERROR.match(text):
                errors.setdefault((None, None, text), log.stem)
                found += 1
        summaries = [m[0] for m in map(TESTS.search, lines) if m]
        failed = any("FAILED **" in text for text in lines)
        succeeded = any("SUCCEEDED **" in text for text in lines)
        status = "FAILED" if failed else "succeeded" if succeeded else "did not finish"
        notes.append(f"{log.stem}: {status}" + (f" — {summaries[-1]}" if summaries else ""))
        if not succeeded and not found:
            errors.setdefault((None, None, f"{log.stem}: no error line found. Last lines:\n" + "\n".join(lines[-40:])), log.stem)

    items = list(errors)
    for file, line, message in items[:MAX_SINGLE]:
        annotate("error", message, file, line, title="iOS build")
    rest = [f"{f}:{n}: {m}" if f else m for f, n, m in items[MAX_SINGLE:]]
    for text in list(chunks(rest))[:3]:
        annotate("error", text, title="More errors")
    for text in list(chunks([f"{f}:{n}: {m}" for f, n, m in warnings]))[:8]:
        annotate("warning", text, title="Warnings in Shui's own code")
    annotate("notice", "\n".join(notes) or "Nothing was built.", title="iOS build results")

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as out:
            out.write("### iOS build\n\n" + "".join(f"- {n}\n" for n in notes))
            out.write(f"\n{len(errors)} errors, {len(warnings)} warnings in Shui's own code\n")
            for heading, found in (("Errors", errors), ("Warnings", warnings)):
                if found:
                    out.write(f"\n#### {heading}\n\n```\n")
                    out.writelines(f"{f}:{n}: {m}\n" if f else f"{m}\n" for f, n, m in found)
                    out.write("```\n")


if __name__ == "__main__":
    main(sys.argv[1])
