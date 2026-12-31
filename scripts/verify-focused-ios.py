"""Refuse an empty, skipped, duplicated or incomplete Studio test run."""
from collections import Counter
from pathlib import Path
import re
import sys

log = Path(sys.argv[1]).read_text(errors="replace")
cases = re.findall(r"Test Case '-\[ModulaTests\.(\w+) (\w+)\]' (passed|failed|skipped)", log)
passed = Counter((suite, name) for suite, name, status in cases if status == "passed")
bad = [(suite, name, state) for suite, name, state in cases if state != "passed"]
if bad or not passed or any(count != 1 for count in passed.values()):
    sys.exit(f"Expected one clean result per focused test. Passed {len(passed)}, other results {bad}")
if sys.argv[2:] == ["--browser"]:
    suite = "BrowserCacheSwitchTests"
    source = Path(f"ios/ModulaTests/{suite}.swift").read_text()
    expected = {(suite, name) for name in re.findall(r"^\s*func (test\w+)\(", source, re.MULTILINE)}
    if len(expected) < 17 or set(passed) != expected:
        sys.exit(f"Browser test coverage mismatch. Missing {sorted(expected - set(passed))}, extra {sorted(set(passed) - expected)}")
    print(f"Verified {len(passed)} distinct passing WebKit tests")
    sys.exit(0)

workflow = Path(".github/workflows/ios-unit-tests.yml").read_text()
section = workflow.split("id: studio\n", 1)[1].split("      - name:", 1)[0]
selectors = re.findall(r"-only-testing:ModulaTests/(\w+)/(\w+)", section)
missing = set(selectors) - set(passed)
if not selectors or missing:
    sys.exit(f"Missing focused test selectors or results {sorted(missing)}")
counts = Counter(suite for suite, name in passed)
for suite, minimum in {"BuilderSigningTests": 38, "RNLocalImportHarnessTests": 12, "StudioGitHubTests": 12}.items():
    if counts[suite] < minimum:
        sys.exit(f"{suite} executed {counts[suite]} of at least {minimum} tests")
print(f"Verified {len(passed)} distinct passing focused tests")
