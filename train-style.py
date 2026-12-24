#!/usr/bin/env python3
"""Glubschi: trainiert einen kleinen Stil-Zusatz (LoRA) aus deinen gemerkten Sätzen – komplett lokal.

Ablauf:
  1. Sätze aus Mein-Stil.json lesen
  2. mit MLX (Apple) einen LoRA-Zusatz für die Aufmerksamkeits-Schichten trainieren
  3. den Zusatz in eine GGUF-Datei umwandeln, die llama.cpp zum Modell dazuladen kann

Ausgabe-Zeilen, die Glubschi liest:
  SCHRITT <Text>          was gerade passiert
  FORTSCHRITT <0-100>     wie weit das Training ist
  VERLUST vorher|nachher  Prüf-Verlust auf zurückgehaltenen Sätzen (kleiner = passt besser zu dir)
  FERTIG <Pfad>           Zusatz geschrieben

Nichts wird hochgeladen; das Skript arbeitet nur mit Dateien auf diesem Mac.
"""
import argparse, json, os, random, re, subprocess, sys, tempfile

RANK, SCALE = 8, 20.0
KEYS = ["self_attn.q_proj", "self_attn.o_proj"]
GGUF_NAME = {"self_attn.q_proj": "attn_q", "self_attn.o_proj": "attn_output"}


def say(kind, text):
    print(f"{kind} {text}", flush=True)


def load_sentences(path):
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    if "entries" in d:
        return [e["text"] for e in d["entries"]]
    return list(d.get("sentences", []))


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--prepare":
        prepare_base(sys.argv[2], sys.argv[3])
        return
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True, help="MLX-Modellordner")
    ap.add_argument("--style", required=True, help="Mein-Stil.json")
    ap.add_argument("--out", required=True, help="Ziel: Stil-Zusatz .gguf")
    ap.add_argument("--epochs", type=float, default=3)
    ap.add_argument("--layers", type=int, default=16)
    ap.add_argument("--lr", type=float, default=5e-5)
    args = ap.parse_args()

    sentences = [s for s in load_sentences(args.style) if len(s.split()) >= 4]
    if len(sentences) < 30:
        say("FEHLER", f"Zu wenig Sätze ({len(sentences)}). Mindestens 30 nötig.")
        sys.exit(2)
    random.Random(7).shuffle(sentences)
    n_valid = max(5, len(sentences) // 10)
    valid, train = sentences[:n_valid], sentences[n_valid:]
    batch = 2
    iters = max(20, min(400, int(len(train) / 5 * max(1, round(args.epochs)) * 2 / batch)))
    say("SCHRITT", f"{len(train)} Sätze zum Lernen, {len(valid)} zum Prüfen, {iters} Schritte")

    work = tempfile.mkdtemp(prefix="glubschi-training-")
    data = os.path.join(work, "data")
    os.makedirs(data)
    # Wie Glubschi später fragt: mehrere deiner Sätze untereinander, je einer pro Zeile.
    # (Einzelsätze würden dem Modell vor allem „nach dem Punkt ist Schluss“ beibringen.)
    def chunks(rows, size, rounds, seed):
        out = []
        for r in range(rounds):
            rs = rows[:]
            random.Random(seed + r).shuffle(rs)
            out += ["\n".join(rs[i:i + size]) for i in range(0, len(rs), size)]
        return out
    sets = {"train": chunks(train, 5, max(1, round(args.epochs)), 11), "valid": chunks(valid, 2, 1, 99)}
    sets["test"] = sets["valid"]
    for name, rows in sets.items():
        with open(os.path.join(data, f"{name}.jsonl"), "w", encoding="utf-8") as f:
            for s in rows:
                f.write(json.dumps({"text": s}, ensure_ascii=False) + "\n")
    adapters = os.path.join(work, "adapters")
    config = {
        "model": args.base, "train": True, "data": data, "adapter_path": adapters,
        "fine_tune_type": "lora", "num_layers": args.layers, "batch_size": batch, "iters": iters,
        "learning_rate": args.lr, "steps_per_report": 5, "steps_per_eval": iters, "val_batches": -1,
        "save_every": iters, "max_seq_length": 256, "grad_checkpoint": False, "seed": 7,
        "lora_parameters": {"rank": RANK, "scale": SCALE, "dropout": 0.05, "keys": KEYS},
    }
    cfg_path = os.path.join(work, "config.yaml")
    with open(cfg_path, "w") as f:
        json.dump(config, f)     # JSON ist gültiges YAML

    say("SCHRITT", "Training läuft …")
    # Gemma 3n in mlx-lm rechnet ohne KV-Cache falsch (die geteilten K/V der hinteren Schichten fehlen):
    # Verlust 6,4 statt 2,9 auf einem normalen Satz. Darum bekommt jeder Trainingsschritt einen frischen Cache.
    runner = (
        "import sys\n"
        "from mlx_lm.models import gemma3n\n"
        "from mlx_lm.models.cache import make_prompt_cache\n"
        "_orig = gemma3n.Model.__call__\n"
        "def _call(self, inputs, cache=None, input_embeddings=None):\n"
        "    if cache is None: cache = make_prompt_cache(self)\n"
        "    return _orig(self, inputs, cache=cache, input_embeddings=input_embeddings)\n"
        "gemma3n.Model.__call__ = _call\n"
        "from mlx_lm import lora\n"
        "sys.argv = ['lora', '-c', sys.argv[1]]\n"
        "lora.main()\n"
    )
    proc = subprocess.Popen([sys.executable, "-c", runner, cfg_path],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                            env={**os.environ, "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1"})
    val = []
    for line in proc.stdout:
        line = line.rstrip()
        plain = re.sub(r"\x1b\[[0-9;]*m", "", line)
        m = re.search(r"Iter (\d+): Train loss ([\d.]+)", plain) or re.match(r"\s*(\d+)\s+([\d.]+)\s*[▼▲]", plain)
        if m:
            say("FORTSCHRITT", min(100, int(int(m.group(1)) * 100 / iters)))
        m = re.search(r"Iter \d+: Val loss ([\d.]+)", plain) or re.match(r"\s*\d+\s+val\s+([\d.]+)", plain)
        if m:
            val.append(float(m.group(1)))
        if os.environ.get("GLUBSCHI_TRAIN_VERBOSE"):
            print("  " + line, file=sys.stderr, flush=True)
    if proc.wait() != 0:
        say("FEHLER", "Training abgebrochen")
        sys.exit(1)
    if len(val) >= 2:
        say("VERLUST", f"{val[0]:.3f}|{val[-1]:.3f}")

    say("SCHRITT", "Zusatz für llama.cpp umwandeln …")
    write_gguf(os.path.join(adapters, "adapters.safetensors"), args.out)
    subprocess.run(["rm", "-rf", work])
    say("FERTIG", args.out)


def prepare_base(src, dst):
    """Einmalig: nur den Textteil des Modells behalten (ohne Bild/Ton) und die Namen so ablegen,
    wie mlx-lm sie für Gemma 3n erwartet („model.language_model.…“)."""
    import glob, shutil
    import mlx.core as mx
    os.makedirs(dst, exist_ok=True)
    weights = {}
    for f in sorted(glob.glob(os.path.join(src, "model*.safetensors"))):
        for k, v in mx.load(f).items():
            if k.startswith("language_model.model."):          # mlx-vlm-Schreibweise
                weights["model.language_model." + k[len("language_model.model."):]] = v
            elif k.startswith("model.language_model."):        # schon passend
                weights[k] = v
    if not weights:
        raise SystemExit("FEHLER keine Sprachmodell-Gewichte gefunden")
    mx.save_safetensors(os.path.join(dst, "model.safetensors"), weights, metadata={"format": "mlx"})
    for f in os.listdir(src):
        if f.endswith((".json", ".jinja", ".model")) and not f.startswith("model.safetensors.index"):
            shutil.copy(os.path.join(src, f), os.path.join(dst, f))
    say("SCHRITT", f"Modell vorbereitet: {len(weights)} Gewichte")


def write_gguf(src, dst):
    import mlx.core as mx
    import numpy as np
    import gguf

    weights = mx.load(src)
    w = gguf.GGUFWriter(dst + ".teil", arch="gemma3n")
    w.add_string("general.type", "adapter")
    w.add_string("adapter.type", "lora")
    w.add_float32("adapter.lora.alpha", SCALE * RANK)   # llama.cpp: Stärke = alpha / Rang
    count = 0
    for key in sorted(weights):
        m = re.search(r"layers\.(\d+)\.(self_attn\.\w+)\.lora_([ab])$", key)
        if not m or m.group(2) not in GGUF_NAME:
            continue
        layer, module, ab = m.groups()
        arr = np.array(weights[key].astype(mx.float32))
        # MLX: a = (ein, Rang), b = (Rang, aus) → GGUF/PEFT: a = (Rang, ein), b = (aus, Rang)
        arr = np.ascontiguousarray(arr.T).astype(np.float16)
        w.add_tensor(f"blk.{layer}.{GGUF_NAME[module]}.weight.lora_{ab}", arr)
        count += 1
    if count == 0:
        raise SystemExit("FEHLER keine LoRA-Gewichte gefunden")
    w.write_header_to_file()
    w.write_kv_data_to_file()
    w.write_tensors_to_file()
    w.close()
    os.replace(dst + ".teil", dst)


if __name__ == "__main__":
    main()
