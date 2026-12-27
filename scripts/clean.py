"""Clean only Kinisi build outputs in macOS temporary directories."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess

OUTPUTS = ("Build", "ModuleCache.noindex", "Index.noindex", "SDKExplicitPrecompiledModules")


def owned_directory(path):
    return (path.is_dir() and path.resolve() == path
            and path.stat().st_uid == os.getuid())


def targets(root):
    cache = root / "kinisi-go-cache"
    if owned_directory(cache) and (cache / "trim.txt").is_file():
        yield cache

    # DerivedData can be directly in a temp directory or in a trial checkout.
    for folder in root.iterdir():
        if not folder.name.startswith(("kinisi-", "kinisi.", "kin-", "tmp.")):
            continue
        if folder == cache or not owned_directory(folder):
            continue
        for base in [folder, *folder.iterdir()]:
            marker = base / "Build/Intermediates.noindex/Kinisi.build"
            if not owned_directory(marker) or not owned_directory(base / "ModuleCache.noindex"):
                continue
            for name in OUTPUTS:
                if owned_directory(base / name):
                    yield base / name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="delete listed outputs")
    args = parser.parse_args()
    roots = {Path("/private/tmp"), Path(os.environ["TMPDIR"]).resolve()}
    paths = sorted(path for root in roots for path in targets(root))
    if not paths:
        print("No temporary Kinisi build outputs found.")
        return
    if args.apply:
        check = subprocess.run(["pgrep", "-x", "xcodebuild|go|swift-build"], capture_output=True)
        if check.returncode != 1 or check.stderr:
            raise SystemExit("Build processes active or unavailable to inspect. Retry when idle.")
    for path in paths:
        print(path)
        if args.apply:
            shutil.rmtree(path)
    print("Removed" if args.apply else "Would remove", len(paths), "directories.")


if __name__ == "__main__":
    main()
