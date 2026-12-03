#!/usr/bin/env python3
"""Per-device pointer settings for the Omarchy ThinkPad Pointer widget."""

import argparse
import fcntl
import json
import math
import os
import re
import shutil
import stat
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path


INPUT_PATH = Path.home() / ".config" / "hypr" / "input.lua"
LOCK_PATH = Path.home() / ".config" / "hypr" / ".rolo-thinkpad-pointer.lock"
START_MARKER = "-- [[ ROLO_THINKPAD_POINTER_START ]]"
END_MARKER = "-- [[ ROLO_THINKPAD_POINTER_END ]]"

ROLES = ("mouse", "trackpad", "trackpoint")
ACCEL_PROFILES = ("adaptive", "flat")
DEVICE_RULE = re.compile(
    r"""hl\.device\s*\(\s*\{\s*name\s*=\s*("(?:\\.|[^"\\])*")(?P<body>.*?)\}\s*\)""",
    re.DOTALL,
)
SENSITIVITY_FIELD = re.compile(r"\bsensitivity\s*=\s*([-+]?(?:\d+(?:\.\d*)?|\.\d+))")
PROFILE_FIELD = re.compile(r'\baccel_profile\s*=\s*"([^"]+)"')
NATURAL_SCROLL_FIELD = re.compile(r"\bnatural_scroll\s*=\s*(true|false)\b")
POINTER_HINTS = ("mouse", "trackpad", "touchpad", "trackpoint", "pointer", "synaptics", "wireless", "bluetooth")
NON_POINTER_HINTS = ("keyboard", "consumer", "button", "power", "sleep")
MAX_CONFIG_BYTES = 1_000_000
MAX_DEVICE_COUNT = 64
MAX_RULE_COUNT = 128


def run_cmd(args):
    try:
        result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=False)
        return result.returncode, result.stdout.strip(), result.stderr.strip()
    except OSError as error:
        return 1, "", str(error)


def safe_name(value):
    name = str(value)
    if not name or len(name) > 512 or any(ord(char) < 32 or ord(char) == 127 for char in name):
        return None
    return name


def validate_sensitivity(value, default=0.0):
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError):
        return default
    if not math.isfinite(number):
        return default
    return round(max(-1.0, min(1.0, number)), 2)


def validate_profile(value, default="adaptive"):
    return value if value in ACCEL_PROFILES else default


def get_option(name, default):
    code, output, _ = run_cmd(["hyprctl", "getoption", name, "-j"])
    if code != 0 or not output:
        return default
    try:
        data = json.loads(output)
    except (TypeError, ValueError):
        return default
    if isinstance(data.get("bool"), bool):
        return data["bool"]
    if "float" in data:
        return validate_sensitivity(data["float"], default)
    if "str" in data and data["str"] in ACCEL_PROFILES:
        return data["str"]
    return default


def global_defaults():
    return {
        "sensitivity": get_option("input:sensitivity", 0.0),
        "accel_profile": get_option("input:accel_profile", "adaptive"),
        "natural_scroll": get_option("input:touchpad:natural_scroll", False),
    }


def read_input():
    if not INPUT_PATH.exists():
        return ""
    if INPUT_PATH.is_symlink():
        raise RuntimeError(f"Refusing to edit symlink: {INPUT_PATH}")
    if not INPUT_PATH.is_file() or INPUT_PATH.stat().st_size > MAX_CONFIG_BYTES:
        raise RuntimeError(f"Refusing to read unexpectedly large or non-regular file: {INPUT_PATH}")
    try:
        return INPUT_PATH.read_text(encoding="utf-8")
    except OSError as error:
        raise RuntimeError(f"Could not read {INPUT_PATH}: {error}") from error


def parse_device_rules(content):
    rules = {}
    for match in DEVICE_RULE.finditer(content):
        try:
            name = safe_name(json.loads(match.group(1)))
        except (TypeError, ValueError):
            continue
        if not name:
            continue
        body = match.group("body")
        record = rules.setdefault(name, {})
        sensitivity_match = SENSITIVITY_FIELD.search(body)
        profile_match = PROFILE_FIELD.search(body)
        natural_scroll_match = NATURAL_SCROLL_FIELD.search(body)
        if sensitivity_match:
            record["sensitivity"] = validate_sensitivity(sensitivity_match.group(1))
        if profile_match:
            record["accel_profile"] = validate_profile(profile_match.group(1))
        if natural_scroll_match:
            record["natural_scroll"] = natural_scroll_match.group(1) == "true"
        if len(rules) > MAX_RULE_COUNT:
            raise RuntimeError("Too many per-device input rules in input.lua")
    return rules


def plugin_block(content):
    if START_MARKER not in content or END_MARKER not in content:
        return None
    if content.index(START_MARKER) > content.index(END_MARKER):
        raise RuntimeError("Pointer plugin markers are out of order in input.lua")
    return content.split(START_MARKER, 1)[1].split(END_MARKER, 1)[0]


def parse_plugin_rules(content):
    body = plugin_block(content)
    return parse_device_rules(body or "")


def read_connected_devices():
    code, output, _ = run_cmd(["hyprctl", "devices", "-j"])
    if code != 0 or not output or len(output) > MAX_CONFIG_BYTES:
        return []
    try:
        data = json.loads(output)
    except (TypeError, ValueError):
        return []
    devices = []
    seen = set()
    for item in data.get("mice", [])[:MAX_DEVICE_COUNT]:
        name = safe_name(item.get("name", ""))
        if name and name not in seen:
            seen.add(name)
            devices.append(name)
    return devices


def classify_device(name):
    lowered = name.lower()
    if "trackpoint" in lowered or "track-point" in lowered:
        return "trackpoint"
    if "trackpad" in lowered or "touchpad" in lowered or "synaptics" in lowered:
        return "trackpad"
    return "mouse"


def is_pointer_rule_name(name):
    lowered = name.lower()
    if any(hint in lowered for hint in NON_POINTER_HINTS):
        return False
    return any(hint in lowered for hint in POINTER_HINTS)


def build_status():
    content = read_input()
    rules = parse_device_rules(content)
    defaults = global_defaults()
    connected = read_connected_devices()
    connected_set = set(connected)

    names_by_role = {role: set() for role in ROLES}
    for name in connected:
        names_by_role[classify_device(name)].add(name)
    for name in rules:
        if is_pointer_rule_name(name):
            names_by_role[classify_device(name)].add(name)

    roles = {}
    for role in ROLES:
        names = sorted(names_by_role[role], key=lambda name: (name not in connected_set, name.casefold()))
        devices = []
        for name in names:
            saved = rules.get(name, {})
            devices.append({
                "name": name,
                "connected": name in connected_set,
                "sensitivity": validate_sensitivity(saved.get("sensitivity", defaults["sensitivity"])),
                "accel_profile": validate_profile(saved.get("accel_profile", defaults["accel_profile"])),
                "natural_scroll": bool(saved.get("natural_scroll", defaults["natural_scroll"])),
            })
        roles[role] = {
            "devices": devices,
            "selected": names[0] if names else "",
        }
    return {"roles": roles}


def lua_string(value):
    # Keep names as UTF-8 source text and escape Lua string delimiters.
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render_plugin_block(records):
    lines = [START_MARKER]
    for name in sorted(records, key=str.casefold):
        values = records[name]
        sensitivity = validate_sensitivity(values.get("sensitivity", 0.0))
        profile = validate_profile(values.get("accel_profile", "adaptive"))
        fields = [
            "name = %s" % lua_string(name),
            "sensitivity = %.2f" % sensitivity,
            "accel_profile = %s" % lua_string(profile),
        ]
        if "natural_scroll" in values:
            fields.append("natural_scroll = %s" % ("true" if values["natural_scroll"] else "false"))
        lines.append("hl.device({ %s })" % ", ".join(fields))
    lines.append(END_MARKER)
    return "\n".join(lines)


def atomic_write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.is_symlink():
        raise RuntimeError(f"Refusing to replace symlink: {path}")
    mode = stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o600
    fd, temp_path = tempfile.mkstemp(dir=str(path.parent), prefix=f".{path.name}.", suffix=".tmp")
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            file.write(content)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temp_path, path)
    except Exception:
        try:
            os.unlink(temp_path)
        except OSError:
            pass
        raise


def backup_input_once(content):
    if START_MARKER in content or not INPUT_PATH.exists():
        return
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup = INPUT_PATH.with_name(f"{INPUT_PATH.name}.bak.{stamp}")
    if backup.exists():
        return
    shutil.copy2(INPUT_PATH, backup)


def update_input(content, records):
    block = render_plugin_block(records)
    if START_MARKER in content and END_MARKER in content:
        pattern = re.compile(re.escape(START_MARKER) + r".*?" + re.escape(END_MARKER), re.DOTALL)
        updated = pattern.sub(lambda _: block, content, count=1)
    elif START_MARKER in content or END_MARKER in content:
        raise RuntimeError("Incomplete pointer plugin markers in input.lua; refusing to overwrite the file")
    else:
        updated = content.rstrip() + "\n\n" + block + "\n" if content else block + "\n"
        backup_input_once(content)
    if updated != content:
        atomic_write(INPUT_PATH, updated)


@contextmanager
def config_lock():
    LOCK_PATH.parent.mkdir(parents=True, exist_ok=True)
    with LOCK_PATH.open("a", encoding="utf-8") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)


def apply_setting(device, sensitivity=None, accel_profile=None, natural_scroll=None):
    device = safe_name(device)
    if not device:
        raise RuntimeError("Invalid device name")
    if natural_scroll is not None and classify_device(device) != "trackpad":
        raise RuntimeError("Natural scrolling can only be set for a trackpad")
    with config_lock():
        content = read_input()
        all_rules = parse_device_rules(content)
        plugin_rules = parse_plugin_rules(content)
        connected = set(read_connected_devices())
        if device not in connected and device not in all_rules:
            raise RuntimeError("Device is no longer available; refresh and select it again")

        defaults = global_defaults()
        current = dict(all_rules.get(device, {}))
        current.update(plugin_rules.get(device, {}))
        current.setdefault("sensitivity", defaults["sensitivity"])
        current.setdefault("accel_profile", defaults["accel_profile"])
        if sensitivity is not None:
            current["sensitivity"] = validate_sensitivity(sensitivity, current["sensitivity"])
        if accel_profile is not None:
            if accel_profile not in ACCEL_PROFILES:
                raise RuntimeError("Unsupported acceleration profile")
            current["accel_profile"] = accel_profile
        if natural_scroll is not None:
            current["natural_scroll"] = natural_scroll
        plugin_rules[device] = current

        update_input(content, plugin_rules)
        code, _, error = run_cmd(["hyprctl", "reload"])
        if code != 0:
            raise RuntimeError(error or "Hyprland config reload failed")
        code, output, _ = run_cmd(["hyprctl", "configerrors"])
        if code == 0 and output:
            raise RuntimeError(output)
        return {"success": True, "pending": device not in connected}


def main():
    parser = argparse.ArgumentParser(description="ThinkPad per-device pointer settings")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("status", help="Print connected and saved pointer settings")

    apply_parser = commands.add_parser(
        "apply",
        help="Set a device's sensitivity, acceleration profile, or trackpad natural scrolling",
    )
    apply_parser.add_argument("--device", required=True)
    apply_parser.add_argument("--sensitivity", type=float)
    apply_parser.add_argument("--accel-profile", choices=ACCEL_PROFILES)
    apply_parser.add_argument("--natural-scroll", choices=("true", "false"))

    args = parser.parse_args()
    try:
        if args.command == "status":
            print(json.dumps(build_status()))
        elif args.command == "apply":
            if args.sensitivity is None and args.accel_profile is None and args.natural_scroll is None:
                raise RuntimeError("No setting was provided")
            natural_scroll = None if args.natural_scroll is None else args.natural_scroll == "true"
            result = apply_setting(args.device, args.sensitivity, args.accel_profile, natural_scroll)
            print(json.dumps(result))
    except (OSError, RuntimeError) as error:
        print(json.dumps({"success": False, "error": str(error)}))


if __name__ == "__main__":
    main()
