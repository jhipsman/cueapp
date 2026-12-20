"""Surface the first distinct simulator failures on the GitHub check itself."""
from pathlib import Path
import re
import sys


def failures(log):
    # Xcode repeats each compiler error once per primary file. Keep the actionable
    # lines, without embedding compiler commands or simulator logs in annotations.
    pattern = re.compile(r"error:|^FAIL:|Precondition failed|: Unexpected character|: Encountered unknown", re.I)
    messages = {}
    stage = None
    for line in log.splitlines():
        if line.startswith("Checking "):
            stage = line
        if pattern.search(line) and not line.lstrip().startswith("|") and "FBSSceneSnapshotErrorDomain" not in line:
            brief = re.sub(r"^.*?/cueapp/cueapp/", "", line.strip())[:600]
            messages[brief] = None
            if len(messages) == 10:
                break
    return list(messages) or ([stage + " failed"] if stage else [])


if __name__ == "__main__":
    log = Path(sys.argv[1]).read_text(errors="replace")
    for message in failures(log):
        print("::error::" + message.replace("%", "%25"))
