"""Puts newly trained weights into Soragh's Core ML model.

    python coreml.py v10.safetensors new.safetensors Ketab.mlpackage new.mlpackage

The network stays the same, so nothing has to be converted: every block of numbers in the package is one of the old
weights (the first layers with their batch normalization worked in), and gets the new values of that weight. Stops if a
single block can't be recognized. Needs numpy and safetensors."""
import json, shutil, struct, sys
from pathlib import Path

import numpy as np
from safetensors import safe_open
from safetensors.numpy import load_file


def blocks(path):
    w = {k: v for k, v in load_file(path).items() if v.dtype == np.float32}
    out = {k: v for k, v in w.items() if not k.startswith("stem.")}
    norms = [k[:-len(".running_var")] for k in w if k.endswith(".running_var")]
    for bn in norms:                # the convolution stands right before its normalization
        head, n = bn.rsplit(".", 1)
        conv = f"{head}.{int(n) - 1}"
        g = w[bn + ".weight"] / np.sqrt(w[bn + ".running_var"] + 1e-5)
        out[conv + ".weight"] = w[conv + ".weight"] * g[:, None, None, None]
        out[conv + ".bias"] = w[bn + ".bias"] - w[bn + ".running_mean"] * g
    return {k: v.astype("<f4").ravel() for k, v in out.items()}


def about(path):
    with safe_open(path, "np") as f: return f.metadata()


def main():
    if len(sys.argv) != 5: sys.exit(__doc__)
    old, new, package, out = sys.argv[1:]
    for key in ("alphabet", "line_height"):
        if about(old)[key] != about(new)[key]: sys.exit(f"the models have a different {key}")
    a, b = json.loads(about(old)["config"]), json.loads(about(new)["config"])
    if any(a[k] != b[k] for k in ("n_classes", "d", "layers", "heads")): sys.exit("the models have different shapes")
    old, new = blocks(old), blocks(new)
    if not all(np.isfinite(v).all() for v in new.values()): sys.exit("the new weights are not all numbers")
    source = Path(package) / "Data/com.apple.CoreML/weights/weight.bin"
    data = bytearray(source.read_bytes())
    count, at, left = struct.unpack_from("<I", data)[0], 64, set(old)
    for _ in range(count):
        mark, kind, size, start = struct.unpack_from("<IIQQ", data, at)
        if mark != 0xDEADBEEF or kind != 2: sys.exit(f"unknown block at {at}")
        here = np.frombuffer(data, "<f4", size // 4, start)
        fits = sorted((float(np.abs(old[k] - here).max()), k) for k in left if old[k].size == here.size)
        if not fits or fits[0][0] > 1e-4 or (len(fits) > 1 and fits[1][0] < 1e-3): sys.exit(f"can't tell which weight is at {start}")
        name = fits[0][1]
        left.remove(name)
        del here
        data[start:start + size] = new[name].tobytes()
        at = (start + size + 63) // 64 * 64
    if left: sys.exit(f"not in the package: {sorted(left)}")
    if Path(out).exists(): sys.exit(f"{out} is there already")
    shutil.copytree(package, out)
    (Path(out) / "Data/com.apple.CoreML/weights/weight.bin").write_bytes(data)
    print(f"{count} blocks replaced: {out}")


if __name__ == "__main__": main()
