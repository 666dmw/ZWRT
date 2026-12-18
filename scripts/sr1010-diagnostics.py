"""Collect complete OpenWrt diagnostics from the runner's workspace on failure."""
import re
import shutil
import tarfile
from pathlib import Path

LOGS = Path("zwrt/logs")
FAILURE = re.compile(
    r"(?i)(?:\b(?:fatal )?error:|^make(?:\[\d+\])?: \*\*\*|failed to build"
    r"|missing dependencies|undefined reference|undefined symbol|no rule to make"
    r"|undefined!|patch failed|hunk #\d+ failed|no space left on device"
    r"|cannot find -l|killed signal|dependency on .* which does not exist"
    r"|missing kmod-|^missing |^traceback \(|^assertionerror|^exception:)"
)
SOURCE = re.compile(r"^\s*ERROR:\s+(package/[\w.+/-]+)\s+failed to build")


def main():
    failed = set()
    errors = LOGS / "package/error.txt"
    if errors.is_file():
        for line in errors.read_text(errors="replace").splitlines():
            match = SOURCE.match(line)
            if match and ".." not in Path(match[1]).parts:
                failed.add(match[1])
    logs = sorted(p for p in LOGS.rglob("*.txt") if p.is_file() and not p.is_symlink())
    steps = [Path(name + ".log") for name in ("configure", "toolchain", "build")]
    with open("all-errors.txt", "w", encoding="utf-8") as report:
        for name in sorted(failed):
            print("Failed package", name, file=report)
        for path in logs + steps:
            if not path.is_file() or path.is_symlink():
                continue
            with path.open(errors="replace") as src:
                for number, line in enumerate(src, 1):
                    if FAILURE.search(line):
                        print(f"{path.as_posix()}:{number}: {line.rstrip(chr(10))}", file=report)
    # Keep the previous quick-access file layout, including every build variant.
    # The archive also covers errors missing from logs/package/error.txt.
    with tarfile.open("openwrt-logs.tar.gz", "w:gz", compresslevel=1) as archive:
        for path in logs:
            relative = path.relative_to(LOGS)
            archive.add(path, arcname="logs/" + relative.as_posix(), recursive=False)
            if any(parent.as_posix() in failed for parent in relative.parents):
                dest = Path("failed-packages/logs") / relative
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, dest)
    print(f"Collected {len(logs)} log files, {len(failed)} failed source packages.")


if __name__ == "__main__":
    main()
