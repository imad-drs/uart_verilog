# record.py : save gestures sent by the Nucleo (USART2 / ST-LINK COM port) to data/<shape>/NNN.csv
# Usage:  python record.py --port COM5 --shape circle --count 30
# Close PuTTY first (only one program can open the COM port).
import argparse, os, serial
from common import SHAPES, SAMPLES, AXES, DATA_DIR

ap = argparse.ArgumentParser()
ap.add_argument("--port", required=True)
ap.add_argument("--shape", required=True, choices=SHAPES)
ap.add_argument("--count", type=int, default=30)
args = ap.parse_args()

folder = os.path.join(DATA_DIR, args.shape)
os.makedirs(folder, exist_ok=True)
n = len([f for f in os.listdir(folder) if f.endswith(".csv")])
target = n + args.count
print(f"{args.shape}: {n} already saved. Press the blue button and draw. Ctrl+C to stop.")

ser = serial.Serial(args.port, 115200, timeout=1)
rows, recording = [], False
while n < target:
    line = ser.readline().decode(errors="ignore").strip()
    if line == "S":
        rows, recording = [], True
    elif line == "E" and recording:
        recording = False
        if len(rows) == SAMPLES:
            path = os.path.join(folder, f"{args.shape}_{n:03d}.csv")
            with open(path, "w") as f:
                f.write("\n".join(",".join(r) for r in rows) + "\n")
            n += 1
            print(f"  saved {path}  ({n}/{target})")
        else:
            print(f"  ignored: got {len(rows)} samples, expected {SAMPLES}")
    elif recording:
        parts = line.split(",")
        if len(parts) == AXES:
            rows.append(parts)
    elif line:
        print("  nucleo:", line)
print("done")
