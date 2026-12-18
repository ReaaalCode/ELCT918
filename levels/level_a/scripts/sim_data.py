"""Write the simulation files of the Level A Point 3 test (one image) into a folder.

Used by create_project.tcl so the Vivado project can run alexnet_tb.
    python levels/level_a/scripts/sim_data.py <folder> [image]
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "point_3"))
from run import prepare  # noqa: E402

folder = Path(sys.argv[1])
folder.mkdir(parents=True, exist_ok=True)
image = int(sys.argv[2]) if len(sys.argv) > 2 else 1
name, _ = prepare(folder, image)
print(f"Level A simulation data for {name} -> {folder}")
