"""Stream the project's exact ImageNet validation subset from Hugging Face."""

import json
import re
from getpass import getpass
from io import BufferedIOBase
from pathlib import Path

from huggingface_hub import HfFileSystem
from pyarrow.parquet import ParquetFile


ROOT = Path(__file__).resolve().parents[1]
FILENAME = re.compile(r"(ILSVRC2012_val_(\d{8}))(?:_(n\d{8}))?\.JPEG$", re.I)
READ_SIZE = 2 * 1024 * 1024


class ChunkedReader(BufferedIOBase):
    """Keep a single large Parquet read from becoming a large HTTP request."""

    def __init__(self, source):
        super().__init__()
        self.source = source

    def readable(self):
        return True

    def seekable(self):
        return True

    def tell(self):
        return self.source.tell()

    def seek(self, offset, whence=0):
        return self.source.seek(offset, whence)

    def read(self, size=-1):
        if size < 0:
            size = self.source.size - self.tell()
        result = bytearray()
        while len(result) < size:
            block = self.source.read(min(READ_SIZE, size - len(result)))
            if not block:
                break
            result.extend(block)
        return bytes(result)


def validation_rows(token):
    fs = HfFileSystem(token=token)
    paths = sorted(fs.glob("datasets/ILSVRC/imagenet-1k/data/validation-*.parquet"))
    if not paths:
        raise ValueError("No ImageNet validation Parquet shards found")
    for path in paths:
        print(f"Reading {Path(path).name} in small requests", flush=True)
        with fs.open(path, "rb", block_size=READ_SIZE, cache_type="none") as source:
            with ChunkedReader(source) as reader:
                parquet = ParquetFile(reader, pre_buffer=False)
                for batch in parquet.iter_batches(batch_size=32, columns=["image", "label"]):
                    yield from batch.to_pylist()


def main():
    classes = json.loads((ROOT / "data/imagenet_class_index.json").read_text())
    wnids = [classes[str(index)][0] for index in range(1000)]
    if wnids != sorted(wnids):
        raise ValueError("Expected ImageNet class indices in sorted WordNet ID order")
    token = getpass("Hugging Face read token (hidden): ").strip()
    if not token:
        raise ValueError("A Hugging Face read token is required")
    output = ROOT / "data/raw"
    output.mkdir(parents=True, exist_ok=True)
    missing = set(range(1, 101))

    for row in validation_rows(token):
        image = row["image"]
        match = FILENAME.search(image["path"] or "")
        if not match:
            raise ValueError("Hugging Face did not preserve the original validation filenames")
        stem, number, filename_wnid = match.groups()
        index = int(number)
        if index not in missing:
            continue
        label = row["label"]
        if not 0 <= label < len(wnids):
            raise ValueError(f"Invalid label for {stem}: {label}")
        wnid = wnids[label]
        if filename_wnid and filename_wnid != wnid:
            raise ValueError(f"Filename and dataset label disagree for {stem}")
        payload = image["bytes"]
        if not payload or not payload.startswith(b"\xff\xd8"):
            raise ValueError(f"Expected JPEG bytes for {stem}")
        target = output / f"{stem}_{wnid}.JPEG"
        partial = target.with_suffix(".part")
        partial.write_bytes(payload)
        partial.replace(target)
        missing.remove(index)
        if len(missing) % 10 == 0:
            print(f"Saved {100 - len(missing)}/100 images", flush=True)
        if not missing:
            return

    raise ValueError(f"Validation stream ended with {len(missing)} required images missing")


if __name__ == "__main__":
    main()
