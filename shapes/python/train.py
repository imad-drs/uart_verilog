# train.py : train the 4-shape network on data/, quantize it to int8, write nn/weights.h
# Usage:  python train.py
import os
import numpy as np
import tensorflow as tf
from common import SHAPES, SAMPLES, AXES, N_IN, HERE, load_dataset, preprocess

rng = np.random.default_rng(0)
tf.random.set_seed(0)
HIDDEN = [64, 32]          # must be multiples of 16 (accelerator block size), max 64
N_AUG = 20                 # augmented copies per training recording

# ---------- 1. load and split (80 % train, 20 % test, per shape) ----------
raw, y = load_dataset()
print("recordings per shape:", {s: int((y == c).sum()) for c, s in enumerate(SHAPES)})
if len(raw) == 0:
    raise SystemExit("no data: run record.py first")
test_idx = np.concatenate([rng.permutation(np.where(y == c)[0])[: max(1, (y == c).sum() // 5)]
                           for c in range(len(SHAPES))])
train_mask = np.ones(len(y), bool); train_mask[test_idx] = False
raw_tr, y_tr, raw_te, y_te = raw[train_mask], y[train_mask], raw[test_idx], y[test_idx]

# ---------- 2. augmentation: shift in time, stretch, scale, noise ----------
def augment(g):
    t = np.arange(SAMPLES)
    stretch = rng.uniform(0.85, 1.15)
    shift = rng.uniform(-12, 12)
    src = np.clip((t - SAMPLES / 2) * stretch + SAMPLES / 2 + shift, 0, SAMPLES - 1)
    out = np.stack([np.interp(src, t, g[:, a]) for a in range(AXES)], axis=1)
    out *= rng.uniform(0.8, 1.2)                         # draw bigger / smaller
    out += rng.normal(0, 0.03, AXES) * g.std(axis=0)     # small offset drift
    out += rng.normal(0, 1, out.shape) * 0.03 * g.std(axis=0)
    return out

aug = [raw_tr] + [np.array([augment(g) for g in raw_tr]) for _ in range(N_AUG)]
raw_aug = np.concatenate(aug).astype(np.float32)
y_aug = np.tile(y_tr, N_AUG + 1)

# ---------- 3. scale each axis, choose the int8 input scale ----------
x_aug = preprocess(raw_aug)
inv_std = 1.0 / (x_aug.reshape(-1, AXES).std(axis=0) + 1e-6)
m = np.percentile(np.abs(x_aug * inv_std), 99.9)
in_exp = int(np.floor(np.log2(127 / m)))
in_scale = (inv_std * 2.0 ** in_exp).astype(np.float32)

def to_int8(raw_g):
    x = preprocess(raw_g) * in_scale
    return np.clip(np.floor(x + 0.5), -127, 127).reshape(len(raw_g), N_IN).astype(np.int32)

xq_aug, xq_te = to_int8(raw_aug), to_int8(raw_te)
xf_aug, xf_te = xq_aug / 2.0 ** in_exp, xq_te / 2.0 ** in_exp   # float version the network trains on

# ---------- 4. train ----------
model = tf.keras.Sequential([tf.keras.Input((N_IN,))] +
                            sum([[tf.keras.layers.Dense(h, activation="relu"),
                                  tf.keras.layers.Dropout(0.2)] for h in HIDDEN], []) +
                            [tf.keras.layers.Dense(len(SHAPES))])
model.compile("adam", tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True), metrics=["accuracy"])
model.fit(xf_aug, y_aug, epochs=40, batch_size=64, verbose=2, validation_data=(xf_te, y_te))
print(f"float test accuracy: {model.evaluate(xf_te, y_te, verbose=0)[1]:.3f}")

# ---------- 5. quantize: int8 weights, power-of-two scales so each layer ends with a shift ----------
dense = [l for l in model.layers if isinstance(l, tf.keras.layers.Dense)]
layers, a_float, e_in = [], xf_aug, in_exp
for i, d in enumerate(dense):
    W, b = d.get_weights()                                   # W: (n_in, n_out)
    pw = int(np.floor(np.log2(127 / np.abs(W).max())))
    Wq = np.clip(np.round(W * 2.0 ** pw), -127, 127).astype(np.int32)
    e = pw + e_in                                            # exponent of the accumulator
    bq = np.round(b * 2.0 ** e).astype(np.int64)
    shift = 0
    if i < len(dense) - 1:
        a_float = np.maximum(a_float @ W + b, 0)
        pout = int(np.floor(np.log2(127 / max(np.percentile(a_float, 99.9), 1e-6))))
        shift = max(e - pout, 0)
        e_in = e - shift
    layers.append((Wq, bq, shift))

def int_infer(xq):
    a = xq
    for i, (Wq, bq, shift) in enumerate(layers):
        acc = a @ Wq + bq
        if i == len(layers) - 1:
            return acc
        a = np.minimum(np.maximum(acc, 0) >> shift, 127)

scores_te = int_infer(xq_te)
pred = scores_te.argmax(1)
print(f"int8 test accuracy (what the board will do): {(pred == y_te).mean():.3f}")
print("confusion matrix (rows = true, cols = predicted):", SHAPES)
for c in range(len(SHAPES)):
    print(f"  {SHAPES[c]:>9}", [int(((y_te == c) & (pred == k)).sum()) for k in range(len(SHAPES))])

# ---------- 6. export nn/weights.h ----------
n_in = [128] + HIDDEN
n_out = HIDDEN + [len(SHAPES)]
wbytes, wbase, boff, biases = [], [], [], []
for (Wq, bq, _), ni in zip(layers, n_in):
    Wp = np.zeros((ni, Wq.shape[1]), np.int32); Wp[: Wq.shape[0]] = Wq   # pad inputs with zeros
    wbase.append(len(wbytes) // 16); boff.append(len(biases))
    rows = Wp.T.reshape(-1).tolist()
    rows += [0] * (-len(rows) % 16)
    wbytes += rows; biases += bq.tolist()
assert len(wbytes) <= 16384, "too many weights for the 16 KB weight RAM"

pick = np.concatenate([np.where(y_te == c)[0][:2] for c in range(len(SHAPES))])
tx = np.zeros((len(pick), 128), np.int32); tx[:, :N_IN] = xq_te[pick]

def arr(v, per=16):
    v = [str(int(t)) for t in v]
    return ",\n".join("    " + ", ".join(v[i:i + per]) for i in range(0, len(v), per))

out = os.path.join(HERE, "..", "nn", "weights.h")
with open(out, "w") as f:
    f.write("// weights.h : generated by python/train.py, do not edit by hand\n#ifndef WEIGHTS_H\n#define WEIGHTS_H\n#include <stdint.h>\n\n")
    f.write(f"#define NN_SAMPLES {SAMPLES}\n#define NN_AXES {AXES}\n#define NN_DECIM {SAMPLES // 20}\n")
    f.write(f"#define NN_IN {N_IN}\n#define NN_IN_PAD 128\n#define NN_OUT {len(SHAPES)}\n#define NN_LAYERS {len(layers)}\n")
    f.write(f"#define NN_W_BYTES {len(wbytes)}\n#define NN_N_TEST {len(pick)}\n\n")
    f.write("static const char *const nn_names[NN_OUT] = {" + ", ".join(f'"{s.upper()}"' for s in SHAPES) + "};\n")
    f.write("static const float nn_in_scale[NN_AXES] = {" + ", ".join(f"{v:.8e}f" for v in in_scale) + "};\n")
    for name, v in [("nn_n_in", n_in), ("nn_n_out", n_out), ("nn_shift", [l[2] for l in layers]),
                    ("nn_wbase", wbase), ("nn_boff", boff)]:
        f.write(f"static const int {name}[NN_LAYERS] = {{{', '.join(map(str, v))}}};\n")
    f.write(f"\n// weights: layer by layer, row by row, each row = n_in int8 (byte image of the FPGA weight RAM)\n")
    f.write(f"static const int8_t nn_w[NN_W_BYTES] __attribute__((aligned(4))) = {{\n{arr(wbytes)}\n}};\n")
    f.write(f"static const int32_t nn_b[{len(biases)}] = {{\n{arr(biases, 8)}\n}};\n\n")
    f.write("// test vectors: int8 inputs and the scores Python expects\n")
    f.write("static const int8_t nn_test_x[NN_N_TEST][128] = {\n" +
            ",\n".join("  {" + ", ".join(map(str, r)) + "}" for r in tx) + "\n};\n")
    f.write("static const int nn_test_label[NN_N_TEST] = {" + ", ".join(str(int(v)) for v in y_te[pick]) + "};\n")
    f.write("static const int32_t nn_test_scores[NN_N_TEST][NN_OUT] = {\n" +
            ",\n".join("  {" + ", ".join(map(str, r)) + "}" for r in scores_te[pick]) + "\n};\n#endif\n")
print("wrote", os.path.abspath(out))
