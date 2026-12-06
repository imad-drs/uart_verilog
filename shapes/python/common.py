# common.py : shared settings and preprocessing (must match nn/nn_ref.c)
import glob, os
import numpy as np

SHAPES   = ["circle", "square", "triangle", "zigzag"]   # class 0..3, change names here if you like
SAMPLES  = 100     # 2 s at 50 Hz
AXES     = 6       # ax ay az gx gy gz
DECIM    = 5       # average every 5 samples -> 20 time steps
N_IN     = SAMPLES // DECIM * AXES   # 120
HERE     = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(HERE, "..", "data")


def load_dataset():
    """Returns raw (N,100,6) int16 array and labels (N,)."""
    X, y = [], []
    for c, name in enumerate(SHAPES):
        for f in sorted(glob.glob(os.path.join(DATA_DIR, name, "*.csv"))):
            a = np.loadtxt(f, delimiter=",", dtype=np.int32)
            if a.shape == (SAMPLES, AXES):
                X.append(a); y.append(c)
    return np.array(X, dtype=np.float32), np.array(y)


def preprocess(raw):
    """raw (N,100,6) -> (N,120) float, before per-axis scaling."""
    raw = raw.astype(np.float32)
    raw = raw - raw.mean(axis=1, keepdims=True)                  # remove gravity / offsets
    x = raw.reshape(len(raw), SAMPLES // DECIM, DECIM, AXES).mean(axis=2)
    return x                                                       # (N,20,6)
