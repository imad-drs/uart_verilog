# build_sw.py : creates the Vitis platform + application for the gesture project and builds them.
#   vitis -s build_sw.py          (run after build_hw.tcl)
# Workspace: <FPGA Zybo>\vitis_ws.  Result: vitis_ws\gesture_app\build\gesture_app.elf
import os, re, shutil
import vitis

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                      # ...\gesture_zybo
BASE = os.path.dirname(ROOT)                      # ...\FPGA Zybo
XSA = os.path.join(BASE, "vivado", "p5_gesture", "system_wrapper.xsa")
WS = os.path.join(BASE, "vitis_ws")
PF, APP, DOM, CPU = "zybo_gesture_pf", "gesture_app", "standalone_ps7_cortexa9_0", "ps7_cortexa9_0"

if not os.path.isfile(XSA):
    raise SystemExit(f"XSA not found: {XSA}. Run build_hw.tcl first.")
if os.path.isdir(WS):                              # rebuild from scratch (only our own workspace)
    extra = set(os.listdir(WS)) - {PF, APP, "_ide", ".metadata", "logs", ".gitignore", "vitis-comp.json", ".rigel_lopper"}
    if extra:
        raise SystemExit(f"{WS} holds other things ({sorted(extra)}): move them or pick another folder.")
    shutil.rmtree(WS)

# the platform step calls sdtgen, which lives in Vivado\bin
VIVADO_BIN = r"C:\AMDDesignTools\2026.1\Vivado\bin"
if shutil.which("sdtgen") is None and os.path.isdir(VIVADO_BIN):
    os.environ["PATH"] = VIVADO_BIN + os.pathsep + os.environ["PATH"]

client = vitis.create_client()
client.set_workspace(path=WS)

print("=== platform")
platform = client.create_platform_component(name=PF, hw_design=XSA, os="standalone", cpu=CPU, domain_name=DOM)
platform.build()
xpfm = os.path.join(WS, PF, "export", PF, PF + ".xpfm")
print("platform:", xpfm)

print("=== application")
app = client.create_app_component(name=APP, platform=xpfm, domain=DOM)
app.import_files(from_loc=os.path.join(ROOT, "vitis"), files=["gesture_app.c"], dest_dir_in_cmp="src")
app.import_files(from_loc=os.path.join(ROOT, "nn"), files=["nn_ref.c", "nn_ref.h", "weights.h"],
                 dest_dir_in_cmp="src")

# -O2, so the ARM vs FPGA speed comparison is fair
cfg = os.path.join(WS, APP, "src", "UserConfig.cmake")
if os.path.isfile(cfg):
    txt = open(cfg).read()
    new, n = re.subn(r"set\(USER_COMPILE_OPTIMIZATION_LEVEL[^)]*\)", "set(USER_COMPILE_OPTIMIZATION_LEVEL -O2)", txt)
    if n == 0:
        new = txt + "\nset(USER_COMPILE_OPTIMIZATION_LEVEL -O2)\n"
    open(cfg, "w").write(new)
    print("UserConfig.cmake: optimization set to -O2")
else:
    print("WARNING: UserConfig.cmake not found, set -O2 by hand in the application settings")

app.build()
elf = os.path.join(WS, APP, "build", APP + ".elf")
print("ELF:", elf, "(found)" if os.path.isfile(elf) else "(NOT FOUND: check the build log)")
vitis.dispose()
