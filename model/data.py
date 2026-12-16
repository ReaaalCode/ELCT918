"""ImageNet validation subset: images, labels and preprocessing.

Phase 0 of the project (docs/01_phase_plan.md). Builds `data/subset/` from a raw
folder of ILSVRC2012 validation images, using one of three label sources:

  1. filenames that already carry the WNID, e.g. ILSVRC2012_val_00000001_n01751748.JPEG
     (Hugging Face imagenet-1k tar layout)
  2. the official devkit: ILSVRC2012_validation_ground_truth.txt + meta.mat
  3. Kaggle's LOC_val_solution.csv

Label convention: torchvision class index = position of the WNID in the sorted list
of the 1000 ILSVRC2012 WNIDs. The official ground-truth file uses ILSVRC2012_IDs,
which are a different numbering -- they are always converted through the WNID.

Usage:
    python model/data.py --raw data/raw [--devkit DIR | --loc-csv FILE] [--count 100]
"""
from __future__ import annotations

import argparse
import csv
import json
import re
import shutil
import urllib.request
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
SUBSET_DIR = ROOT / "data" / "subset"
CLASS_INDEX_URL = "https://storage.googleapis.com/download.tensorflow.org/data/imagenet_class_index.json"
CLASS_INDEX_CACHE = ROOT / "data" / "imagenet_class_index.json"
NAME_RE = re.compile(r"ILSVRC2012_val_(\d{8})(?:_(n\d{8}))?\.JPEG$", re.IGNORECASE)


# --------------------------------------------------------------------------- labels
def sorted_wnids() -> list[str]:
    """The 1000 WNIDs in torchvision class-index order (sorted)."""
    if not CLASS_INDEX_CACHE.exists():
        CLASS_INDEX_CACHE.parent.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(CLASS_INDEX_URL, CLASS_INDEX_CACHE)
    table = json.loads(CLASS_INDEX_CACHE.read_text())
    wnids = [table[str(i)][0] for i in range(1000)]
    assert wnids == sorted(wnids), "class index file is not in sorted-WNID order"
    return wnids


def labels_from_devkit(devkit: Path) -> dict[int, str]:
    """Image number -> WNID from the official devkit (ILSVRC2012_ID -> WNID via meta.mat)."""
    from scipy.io import loadmat

    gt = next(devkit.rglob("ILSVRC2012_validation_ground_truth.txt"))
    meta = next(devkit.rglob("meta.mat"))
    synsets = loadmat(meta, squeeze_me=True)["synsets"]
    id_to_wnid = {int(s["ILSVRC2012_ID"]): str(s["WNID"]) for s in synsets if int(s["num_children"]) == 0}
    ids = [int(line) for line in gt.read_text().split()]
    return {n + 1: id_to_wnid[i] for n, i in enumerate(ids)}


def labels_from_loc_csv(path: Path) -> dict[int, str]:
    """Image number -> WNID from Kaggle LOC_val_solution.csv."""
    out = {}
    with path.open(newline="") as f:
        for row in csv.DictReader(f):
            m = NAME_RE.match(row["ImageId"] + ".JPEG")
            out[int(m.group(1))] = row["PredictionString"].split()[0]
    return out


# --------------------------------------------------------------------------- preprocessing
def preprocess():
    """The exact torchvision transform for AlexNet IMAGENET1K_V1:
    resize shorter side to 256 (bilinear, antialias), center-crop 224, /255, ImageNet normalize."""
    from torchvision.models import AlexNet_Weights

    return AlexNet_Weights.IMAGENET1K_V1.transforms()


def load_subset() -> tuple[np.ndarray, np.ndarray, list[str]]:
    """(inputs float32 [N,3,224,224], labels int64 [N], file names) from data/subset/."""
    inputs = np.load(SUBSET_DIR / "inputs_fp32.npy")
    with (SUBSET_DIR / "labels.csv").open(newline="") as f:
        rows = list(csv.DictReader(f))
    return inputs, np.array([int(r["index"]) for r in rows]), [r["file"] for r in rows]


# --------------------------------------------------------------------------- build
def build(raw: Path, count: int, devkit: Path | None, loc_csv: Path | None) -> None:
    from PIL import Image

    files = {}
    for p in raw.rglob("*"):
        m = NAME_RE.match(p.name)
        if m and int(m.group(1)) <= count:
            files[int(m.group(1))] = (p, m.group(2))
    missing = [n for n in range(1, count + 1) if n not in files]
    if missing:
        raise SystemExit(f"missing {len(missing)} images, e.g. val_{missing[0]:08d}")

    if devkit:
        wnid_of = labels_from_devkit(devkit)
    elif loc_csv:
        wnid_of = labels_from_loc_csv(loc_csv)
    else:
        wnid_of = {n: w for n, (_, w) in files.items()}
        if None in wnid_of.values():
            raise SystemExit("filenames carry no WNID: pass --devkit or --loc-csv")

    wnids = sorted_wnids()
    index = {w: i for i, w in enumerate(wnids)}
    from torchvision.models import AlexNet_Weights
    names = AlexNet_Weights.IMAGENET1K_V1.meta["categories"]

    img_dir = SUBSET_DIR / "images"
    img_dir.mkdir(parents=True, exist_ok=True)
    tf = preprocess()
    tensors, rows = [], []
    for n in range(1, count + 1):
        src, _ = files[n]
        name = f"ILSVRC2012_val_{n:08d}.JPEG"
        shutil.copyfile(src, img_dir / name)
        img = Image.open(src).convert("RGB")
        tensors.append(tf(img).numpy())
        w = wnid_of[n]
        rows.append({"file": name, "wnid": w, "index": index[w], "class": names[index[w]],
                     "orig_w": img.width, "orig_h": img.height})

    inputs = np.stack(tensors).astype(np.float32)
    np.save(SUBSET_DIR / "inputs_fp32.npy", inputs)
    with (SUBSET_DIR / "labels.csv").open("w", newline="") as f:
        wr = csv.DictWriter(f, fieldnames=list(rows[0]))
        wr.writeheader()
        wr.writerows(rows)

    print(f"{count} images -> {SUBSET_DIR}")
    print(f"inputs {inputs.shape}, range [{inputs.min():.3f}, {inputs.max():.3f}]")
    print(f"distinct classes: {len({r['index'] for r in rows})}")
    for r in rows[:5]:
        print(f"  {r['file']}  {r['wnid']}  idx={r['index']:4d}  {r['class']}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--raw", type=Path, default=ROOT / "data" / "raw")
    ap.add_argument("--count", type=int, default=100)
    ap.add_argument("--devkit", type=Path)
    ap.add_argument("--loc-csv", type=Path)
    a = ap.parse_args()
    build(a.raw, a.count, a.devkit, a.loc_csv)
