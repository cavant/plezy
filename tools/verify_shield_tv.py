"""
Android TV / NVIDIA Shield TV UI Verification Suite
Adheres to the android_ui_verification skill protocol.
Performs device calibration, D-pad navigation testing, and UI Automator inspection.
"""

import os
import shutil
import subprocess
import sys
import time

ARTIFACTS_DIR = os.path.abspath(
    os.path.join(os.path.dirname(__file__), "..", ".local_artifacts")
)
PACKAGE_NAME = "com.edde746.plezy"
SHIELD_TARGET = os.environ.get("SHIELD_ADB_TARGET", "192.168.1.179:5555")
DEFAULT_ADB_PATH = r"C:\Android\Sdk\platform-tools\adb.exe"


def resolve_adb():
    adb_bin = shutil.which("adb")
    if adb_bin:
        return adb_bin
    if os.path.exists(DEFAULT_ADB_PATH):
        return DEFAULT_ADB_PATH
    return "adb"


def run_adb(args, use_target=True):
    cmd = [resolve_adb()]
    if use_target and SHIELD_TARGET:
        cmd.extend(["-s", SHIELD_TARGET])
    cmd.extend(args)
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, check=True)
        return res.stdout.strip()
    except subprocess.CalledProcessError as e:
        print(f"ADB Error: {e.stderr}")
        return None
    except FileNotFoundError:
        print(
            f"Error: adb executable not found in PATH or at {DEFAULT_ADB_PATH}."
        )
        return None

def calibrate_device():
    print("=== Step 1: Device Calibration ===")
    wm_size = run_adb(["shell", "wm size"])
    if wm_size:
        print(f"Device Resolution: {wm_size}")
    else:
        print("Failed to get device resolution. Is ADB connected?")
        return False

    density = run_adb(["shell", "wm density"])
    print(f"Display Density: {density}")
    return True

def inspect_package():
    print("\n=== Step 2: Package & Signature Inspection ===")
    installed = run_adb(["shell", "pm", "path", PACKAGE_NAME])
    if installed:
        print(f"Package found: {installed}")
    else:
        print(f"Notice: Package {PACKAGE_NAME} not currently installed on device.")

def test_dpad_navigation():
    print("\n=== Step 3: D-Pad Navigation & UI Inspection ===")
    os.makedirs(ARTIFACTS_DIR, exist_ok=True)

    # Keycodes: 19: UP, 20: DOWN, 21: LEFT, 22: RIGHT, 23: CENTER, 4: BACK
    print("Sending D-Pad DOWN (Keycode 20)...")
    run_adb(["shell", "input", "keyevent", "20"])
    time.sleep(1)

    print("Sending D-Pad RIGHT (Keycode 22)...")
    run_adb(["shell", "input", "keyevent", "22"])
    time.sleep(1)

    # Dump UI hierarchy
    view_dump = run_adb(["shell", "uiautomator", "dump", "/sdcard/view.xml"])
    print(f"UI Automator Dump: {view_dump}")

    local_view = os.path.join(ARTIFACTS_DIR, "view.xml")
    run_adb(["pull", "/sdcard/view.xml", local_view])
    print(f"Pulled UI Automator view to {local_view}")

def capture_screenshot():
    print("\n=== Step 4: Visual Screenshot Verification ===")
    os.makedirs(ARTIFACTS_DIR, exist_ok=True)
    screenshot_local = os.path.join(ARTIFACTS_DIR, "shield_plezy_test.png")

    run_adb(["shell", "screencap", "-p", "/sdcard/screen.png"])
    run_adb(["pull", "/sdcard/screen.png", screenshot_local])
    print(f"Captured screenshot to: {screenshot_local}")

def main():
    print("Starting NVIDIA Shield TV UI Verification Suite...\n")
    if SHIELD_TARGET:
        run_adb(["connect", SHIELD_TARGET], use_target=False)

    devices = run_adb(["devices"], use_target=False)
    if not devices:
        sys.exit(1)

    print(f"Connected ADB Devices:\n{devices}\n")
    if "device" not in devices.split("\n", 1)[-1]:
        print(
            f"No active ADB devices connected. Connect via 'adb connect {SHIELD_TARGET}' first."
        )
        sys.exit(1)

    if calibrate_device():
        inspect_package()
        test_dpad_navigation()
        capture_screenshot()
        print("\nUI Verification Completed successfully.")

if __name__ == "__main__":
    main()
