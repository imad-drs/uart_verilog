# send_test.py : send one recorded gesture to the Zybo through its micro-USB COM port and print the answer.
# Lets you test the Zybo without the Nucleo.  Usage:  python send_test.py --port COM7 ../data/circle/circle_000.csv
# Close PuTTY first.
import argparse, time, serial

ap = argparse.ArgumentParser()
ap.add_argument("--port", required=True)
ap.add_argument("csv")
args = ap.parse_args()

ser = serial.Serial(args.port, 115200, timeout=0.2)
lines = ["S"] + [l.strip() for l in open(args.csv) if l.strip()] + ["E"]
for l in lines:
    ser.write((l + "\r\n").encode())
    time.sleep(0.005)
t = time.time()
while time.time() - t < 2:
    out = ser.read(1000)
    if out:
        print(out.decode(errors="ignore"), end="")
