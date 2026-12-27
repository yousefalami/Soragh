"""Trains Ketab further on the lines made by lines.m. Meant for a GPU (Kaggle); a CPU will do for a try.

    python train.py ketab-ocr v10.safetensors lines held-out out [--epochs 10] [--hours 8] [--lr 1e-4] [--batch 96] [--limit 0]

ketab-ocr is Ketab's source (v1.8.1); its network, labels and measuring are used from train/finetune.py. The rest is
Soragh's: pictures as they are (already cut, straightened and scaled), a learning rate that rises and falls, averaged
weights, and the held-out lines measured in groups, since better on bent lines must not mean worse on flat ones.

A folder of lines has labels.tsv and how.tsv, and either the pictures or one file with all of them, pictures.bin, and
sizes.txt. Writes best.safetensors after every epoch that was better, last.safetensors after every epoch, and log.txt."""
import argparse, io, json, math, random, sys, time, types, unicodedata
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F
from PIL import Image
from safetensors.torch import save_file


def ketab(folder):
    """finetune.py, without the packages it needs only for downloading and for ONNX."""
    folder = Path(folder)
    source = (folder / "src/ketab_ocr/ocr.py").read_text(encoding="utf-8")
    constants = {}
    for line in source.splitlines():
        if line.startswith(("HUB_REPO =", "MAX_WIDTH =", "PAD_RIGHT =")): exec(line, constants)
    package = types.ModuleType("ketab_ocr")
    package.__path__ = [str(folder / "src/ketab_ocr")]
    ocr = types.ModuleType("ketab_ocr.ocr")
    ocr.preprocess = None
    for k in ("HUB_REPO", "MAX_WIDTH", "PAD_RIGHT"): setattr(ocr, k, constants[k])
    hub = types.ModuleType("huggingface_hub")
    hub.hf_hub_download = None
    stand_ins = {"ketab_ocr": package, "ketab_ocr.ocr": ocr, "onnx": types.ModuleType("onnx"), "huggingface_hub": hub}
    real = {k: sys.modules.get(k) for k in stand_ins}
    sys.modules.update(stand_ins)
    sys.path.insert(0, str(folder / "train"))
    import finetune
    for k, m in real.items():       # PyTorch looks for some of them later
        if m: sys.modules[k] = m
        else: del sys.modules[k]
    return finetune


def group(text, how):
    font, side, _size, sag, squeeze = how[:5]
    if not any(unicodedata.bidirectional(c) in ("R", "AL", "L") for c in text) and "،" in text: return "numbers"
    return "bent" if side == "left" and float(squeeze) > .35 else "flat"


def load(folder, alphabet, height, ft, limit=0):
    """[(ink as bytes, target, text, group)]"""
    folder = Path(folder)
    index = {c: i + 1 for i, c in enumerate(alphabet)}
    labels = [l.split("\t", 1) for l in (folder / "labels.tsv").read_text(encoding="utf-8").splitlines()]
    how = [l.split("\t")[1:] for l in (folder / "how.tsv").read_text(encoding="utf-8").splitlines()]
    packed = (folder / "pictures.bin").open("rb") if (folder / "pictures.bin").exists() else None
    sizes = [int(x) for x in (folder / "sizes.txt").read_text().split()] if packed else [0] * len(labels)
    if not len(sizes) == len(labels) == len(how): sys.exit(f"{folder}: {len(sizes)} pictures, {len(labels)} labels, {len(how)} settings")
    lines, unknown, narrow = [], 0, 0
    for (name, text), size, made in zip(labels, sizes, how):
        if limit and len(lines) >= limit: break
        raw = io.BytesIO(packed.read(size)) if packed else folder / name
        text = unicodedata.normalize("NFC", text.strip())
        visual = ft.visual_label(text, base=1)      # lines.m always writes from right to left
        if any(c not in index for c in visual): unknown += 1; continue
        ink = 255 - np.asarray(Image.open(raw).convert("L"), np.uint8)
        if ink.shape[0] != height or ink.shape[1] > ft.MAX_WIDTH: sys.exit(f"{name}: {ink.shape}")
        if (ink.shape[1] + 3) // 4 < len(visual) + 1: narrow += 1; continue
        lines.append((ink, [index[c] for c in visual], text, group(text, made)))
    print(f"{folder}: {len(lines)} lines, {unknown} with unknown characters and {narrow} too narrow left out", flush=True)
    return lines


@torch.no_grad()
def measure(model, lines, height, device, pixels, ft):
    model.eval()
    wrong, total = {}, {}
    for ids in ft.batches(lines, pixels, shuffle=False):
        x, widths, _, _ = ft.collate(lines, ids, height)
        logprobs, lengths = model((x / 255).to(device), widths.to(device))
        for i, best, n in zip(ids, logprobs.argmax(-1).cpu().tolist(), lengths.tolist()):
            g, right = lines[i][3], lines[i][1]     # in the order of the picture: Ketab's own way back fails without letters
            read = [k for q, k in enumerate(best[:n]) if k and (not q or best[q - 1] != k)]
            wrong[g] = wrong.get(g, 0) + ft.edit_distance(read, right)
            total[g] = total.get(g, 0) + len(right)
    return {g: 100 * wrong[g] / total[g] for g in sorted(total)}


def save(model, alphabet, height, path, name):
    config = {**model.config, "dropout": 0.0}
    save_file({k: v.detach().cpu().contiguous() for k, v in model.state_dict().items()}, str(path),
              metadata={"alphabet": json.dumps(alphabet, ensure_ascii=False), "version": name, "line_height": str(height), "config": json.dumps(config)})


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for a in ("ketab", "base", "lines", "held_out", "out"): p.add_argument(a)
    p.add_argument("--epochs", type=int, default=10)
    p.add_argument("--hours", type=float, default=8)
    p.add_argument("--lr", type=float, default=1e-4)
    p.add_argument("--batch", type=int, default=96, help="thousand pixels of line width in a batch")
    p.add_argument("--limit", type=int, default=0, help="only so many lines, for a try")
    a = p.parse_args()
    random.seed(1); np.random.seed(1); torch.manual_seed(1)
    ft, out, begin = ketab(a.ketab), Path(a.out), time.time()
    out.mkdir(parents=True, exist_ok=True)
    device = "cuda" if torch.cuda.is_available() else "cpu"
    fast = device == "cuda"

    model, alphabet, height = ft.load_base(a.base, None)
    model.to(device)
    average = ft.Reader(**model.config).to(device)
    average.load_state_dict(model.state_dict())
    for m in model.modules():       # the published file says 0; a little keeps it from learning the lines by heart
        if isinstance(m, torch.nn.Dropout): m.p = .05
    train = load(a.lines, alphabet, height, ft, a.limit)
    held = load(a.held_out, alphabet, height, ft, a.limit // 4)
    pixels = a.batch * 1024

    log = (out / "log.txt").open("a", encoding="utf-8")
    def say(s):
        print(s, flush=True)
        log.write(s + "\n"); log.flush()
    def show(r): return ", ".join(f"{g} {v:.2f}%" for g, v in r.items())
    before = measure(average, held, height, device, pixels, ft)
    say(f"{len(train)} lines, {device}, {torch.__version__}\nbefore: {show(before)}")
    # Each group against where it began, so that the many flat lines don't decide alone.
    def score(r): return sum(r[g] / max(before[g], .2) for g in r) / len(r)
    best = score(before)

    optimizer = torch.optim.AdamW(model.parameters(), lr=a.lr, weight_decay=.01)
    steps = max(1, len(ft.batches(train, pixels, shuffle=False)) * a.epochs)
    warm = min(500, steps // 10 + 1)
    schedule = torch.optim.lr_scheduler.LambdaLR(optimizer, lambda s: min((s + 1) / warm, .02 + .98 * .5 * (1 + math.cos(math.pi * min(1, s / steps)))))
    scaler = torch.amp.GradScaler("cuda", enabled=fast) if hasattr(torch.amp, "GradScaler") else torch.cuda.amp.GradScaler(enabled=fast)
    keep, step = min(.999, 1 - 10 / (steps + 10)), 0
    for epoch in range(1, a.epochs + 1):
        model.train()
        total, seen, skipped, start = 0., 0, 0, time.time()
        for ids in ft.batches(train, pixels, shuffle=True):
            x, widths, targets, lengths = ft.collate(train, ids, height)
            with torch.autocast(device, torch.float16, enabled=fast):
                logprobs, valid = model((x / 255).to(device, non_blocking=True), widths.to(device))
            loss = F.ctc_loss(logprobs.transpose(0, 1).float(), targets.to(device), valid, lengths.to(device), blank=0, zero_infinity=True)
            optimizer.zero_grad(set_to_none=True)
            if not torch.isfinite(loss): skipped += 1; continue
            scaler.scale(loss).backward()
            scaler.unscale_(optimizer)
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.)
            scaler.step(optimizer)
            scaler.update()
            schedule.step()
            step += 1
            with torch.no_grad():
                for old, new in zip(average.state_dict().values(), model.state_dict().values()):
                    if old.is_floating_point(): old.lerp_(new, 1 - keep)
                    else: old.copy_(new)
            total += loss.item(); seen += 1
            if seen % 200 == 0: print(f"  {seen} batches, loss {total / seen:.3f}, {time.time() - start:.0f} s", flush=True)
        now = measure(average, held, height, device, pixels, ft)
        better = score(now) < best
        say(f"epoch {epoch}: loss {total / max(seen, 1):.3f}, {show(now)}, {time.time() - start:.0f} s" + (f", {skipped} batches skipped" if skipped else "") + (", best so far" if better else ""))
        save(average, alphabet, height, out / "last.safetensors", f"v10-soragh-{epoch}")
        if better:
            best = score(now)
            save(average, alphabet, height, out / "best.safetensors", f"v10-soragh-{epoch}")
        if time.time() - begin + (time.time() - start) * 1.1 > a.hours * 3600:
            say("out of time")
            break


if __name__ == "__main__": main()
