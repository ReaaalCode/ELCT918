"""Extract the project's 100 validation JPEGs from a local or streamed tar."""

import argparse
import shutil
import tarfile
from pathlib import Path, PurePosixPath
from urllib.request import urlopen


def extract_subset(source, output):
    missing = {f"ILSVRC2012_val_{index:08d}.JPEG" for index in range(1, 101)}
    output.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=source, mode="r|*") as archive:
        for member in archive:
            name = PurePosixPath(member.name).name
            if not member.isfile() or name not in missing:
                continue
            temporary = output / f"{name}.part"
            with archive.extractfile(member) as image, temporary.open("wb") as target:
                shutil.copyfileobj(image, target)
            temporary.replace(output / name)
            missing.remove(name)
            if not missing:
                return
    raise ValueError(f"Archive is missing {len(missing)} required images")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", help="Local validation tar or HTTPS download URL")
    parser.add_argument("--output", type=Path, default=Path("data/raw"))
    args = parser.parse_args()
    if args.source.startswith("https://"):
        source = urlopen(args.source, timeout=30)
    else:
        source = Path(args.source).open("rb")
    with source:
        extract_subset(source, args.output)
    print(f"Extracted 100 validation images into {args.output}")


if __name__ == "__main__":
    main()
