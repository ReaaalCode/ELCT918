"""Gate 0: FP32 torchvision AlexNet (IMAGENET1K_V1) top-1 / top-5 on the subset.

Usage: python model/eval_fp32.py
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
import torch
from torchvision.models import AlexNet_Weights, alexnet

sys.path.insert(0, str(Path(__file__).resolve().parent))
from data import load_subset  # noqa: E402


def main() -> None:
    inputs, labels, files = load_subset()
    model = alexnet(weights=AlexNet_Weights.IMAGENET1K_V1).eval()
    with torch.no_grad():
        logits = model(torch.from_numpy(inputs)).numpy()
    top5 = np.argsort(-logits, axis=1)[:, :5]
    top1_acc = 100.0 * np.mean(top5[:, 0] == labels)
    top5_acc = 100.0 * np.mean((top5 == labels[:, None]).any(axis=1))
    print(f"FP32 AlexNet on {len(labels)} images: top-1 {top1_acc:.1f}%  top-5 {top5_acc:.1f}%")
    print("(torchvision reference on full 50k val: top-1 56.52%, top-5 79.07%)")


if __name__ == "__main__":
    main()
