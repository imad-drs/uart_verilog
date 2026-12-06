# check_tools.py : checks that the tools for the gesture project are installed.
# Usage:  python check_tools.py --role malek      (or --role imad, or no option for both)
# Needs only Python. It tries the other packages and tells you what is missing.
import argparse, glob, os, platform, shutil, struct, sys

ap = argparse.ArgumentParser()
ap.add_argument("--role", choices=["malek", "imad", "both"], default="both")
role = ap.parse_args().role
malek, imad = role in ("malek", "both"), role in ("imad", "both")
win = platform.system() == "Windows"
missing = []


def line(ok, name, detail="", required=True):
    tag = "OK     " if ok else ("MISSING" if required else "absent ")
    print(f"  [{tag}] {name:<26} {detail}")
    if required and not ok:
        missing.append(name)


def find(patterns):
    for p in patterns:
        hits = sorted(glob.glob(p))
        if hits:
            return hits[-1]
    return None


print(f"\n== Python ==")
v = sys.version_info
bits = struct.calcsize("P") * 8
line(bits == 64, "Python 64-bit", f"{bits}-bit, {sys.executable}")
line((3, 10) <= (v.major, v.minor) <= (3, 13), "Python 3.10 to 3.13",
     f"you have {v.major}.{v.minor}.{v.micro} (3.12 is safest for TensorFlow)", required=False)

print("\n== Python packages ==")
try:
    import numpy
    line(True, "numpy", numpy.__version__, required=malek)
except ImportError:
    line(False, "numpy", "python -m pip install numpy", required=malek)

try:
    import serial, serial.tools.list_ports
    line(True, "pyserial", serial.__version__, required=malek)
    ports = list(serial.tools.list_ports.comports())
    print("  COM ports now:")
    for p in ports:
        hint = ""
        d = (p.description or "") + " " + (p.manufacturer or "")
        if "STLink" in d or "STMicro" in d:
            hint = "  <- Nucleo (record.py / PuTTY for Malek)"
        elif "USB Serial" in d or "FTDI" in d or "Digilent" in d:
            hint = "  <- probably the Zybo (PuTTY for Imad)"
        print(f"      {p.device:<8} {p.description}{hint}")
    if not ports:
        print("      none: plug in the board(s) and run again")
except ImportError:
    line(False, "pyserial", "python -m pip install pyserial", required=malek)

if malek:
    try:
        os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")
        import numpy as np
        import tensorflow as tf
        m = tf.keras.Sequential([tf.keras.Input((4,)), tf.keras.layers.Dense(4, activation="relu"),
                                 tf.keras.layers.Dense(2)])
        m.compile("adam", tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True))
        m.fit(np.random.rand(16, 4), np.random.randint(0, 2, 16), epochs=2, verbose=0)
        line(True, "tensorflow + keras", f"{tf.__version__}, a tiny model trained fine")
    except Exception as e:
        line(False, "tensorflow + keras", f"{type(e).__name__}: {str(e)[:80]}")

print("\n== Programs ==")
if not win:
    print("  (not Windows: program checks skipped)")
else:
    pf = os.environ.get("ProgramFiles", r"C:\Program Files")
    putty = shutil.which("putty") or find([pf + r"\PuTTY\putty.exe"])
    line(bool(putty), "PuTTY", putty or "install from putty.org")
    if malek:
        ide = find([r"C:\ST\STM32CubeIDE*\STM32CubeIDE\stm32cubeide.exe",
                    pf + r"\STMicroelectronics\STM32CubeIDE*\STM32CubeIDE\stm32cubeide.exe",
                    r"C:\ST\STM32CubeIDE*"])
        line(bool(ide), "STM32CubeIDE", ide or "install from st.com")
        mx = find([pf + r"\STMicroelectronics\STM32Cube\STM32CubeMX\STM32CubeMX.exe",
                   r"C:\ST\STM32CubeMX*"])
        line(bool(mx), "STM32CubeMX", mx or "needed only with CubeIDE 2.0 or newer", required=False)
    if imad:
        roots = [r"C:\AMDDesignTools", r"C:\AMD", r"C:\Xilinx", r"D:\AMDDesignTools", r"D:\AMD", r"D:\Xilinx"]
        viv = find([r + p for r in roots for p in (r"\Vivado\2026.1\bin\vivado.bat",
                                                     r"\2026.1\Vivado\bin\vivado.bat")])
        line(bool(viv), "Vivado 2026.1", viv or "not in C:\\AMD or C:\\Xilinx (fine if you know it works)")
        vit = find([r + p for r in roots for p in (r"\Vitis\2026.1\bin\vitis.bat",
                                                     r"\2026.1\Vitis\bin\vitis.bat")])
        line(bool(vit), "Vitis 2026.1", vit or "add it with the AMD installer (Vitis also needs Vivado)")
        if viv:
            vroot = os.path.dirname(os.path.dirname(viv))
            board = find([vroot + r"\data\xhub\boards\XilinxBoardStore\boards\Xilinx\zybo*"])
            line(bool(board), "Zybo board files", board or "optional: you can pick the part xc7z010clg400-1",
                 required=False)

print()
if missing:
    print("MISSING (required): " + ", ".join(missing))
    sys.exit(1)
print("ALL REQUIRED TOOLS FOUND for role: " + role)
