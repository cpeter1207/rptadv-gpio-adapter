"""Bind the measured workspace report to source, native providers and C callers."""

import hashlib
import json
import os
import sys
from pathlib import Path

ROOTS = (".github", "containers", "debian", "include", "src", "tests", "tools")
FILES = (
    "Cargo.lock",
    "Cargo.toml",
    "Makefile",
    "rptadv_gpio_adapter.pc.in",
    "rust-toolchain.toml",
)
FLAGS = (
    "CARGO",
    "CARGO_ENCODED_RUSTFLAGS",
    "CARGO_BUILD_TARGET",
    "CC",
    "CPPFLAGS",
    "LD_LIBRARY_PATH",
    "LD_PRELOAD",
    "RPT_ADVANCED_LIBDIR",
    "RUSTFLAGS",
    "RUST_TEST_THREADS",
)
OUTPUTS = (
    "coverage.json",
    "descriptor-smoke",
    "device-smoke",
    "test-usb.so",
    "test-modem-ioctl.so",
    "../llvm-cov-target/debug/librptadv_gpio_adapter.so",
)


def sha(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def digest(payload):
    return hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()


def source():
    paths = [Path(name) for name in FILES]
    paths.extend(
        path
        for directory in ROOTS
        for path in Path(directory).rglob("*")
        if path.is_file() and "__pycache__" not in path.parts
    )
    return digest([(str(path), sha(path)) for path in sorted(paths)])


def providers():
    [signaling] = Path("/usr/lib").glob("*/librptadvsignaling.so.1")
    [usb] = Path("/usr/lib").glob("*/libusb-1.0.so.0")
    return {str(path): sha(path) for path in (signaling, usb)}


def inputs(toolchain):
    return {
        "source": source(),
        "machine": os.uname().machine,
        "revision": os.getenv("RPTADV_SOURCE_REVISION", ""),
        "toolchain": toolchain,
        "image": os.getenv("RPTADV_QUALITY_IMAGE") or os.getenv("QUALITY_IMAGE", ""),
        "flags": digest({key: os.getenv(key, "") for key in FLAGS}),
        "providers": providers(),
    }


def main():
    mode, toolchain = sys.argv[1:3]
    directory = Path("build/coverage")
    stamp = directory / "native-evidence.json"
    try:
        before = inputs(toolchain)
        key = digest(before)
        if mode == "inputs":
            print(key)
            return
        outputs = {name: sha(directory / name) for name in OUTPUTS}
        actual = {**before, "outputs": outputs}
        if mode == "record":
            if key != sys.argv[3]:
                raise ValueError("inputs changed during the instrumented suite")
            temp = stamp.with_suffix(".tmp")
            temp.write_text(json.dumps(actual, indent=2) + "\n", encoding="utf-8")
            temp.replace(stamp)
        elif mode == "verify":
            if json.loads(stamp.read_text(encoding="utf-8")) != actual:
                raise ValueError("coverage inputs, C fixtures or report changed")
            print("Verified the existing instrumented workspace report.")
        else:
            raise ValueError(f"unknown coverage evidence operation: {mode}")
    except (KeyError, OSError, ValueError) as error:
        raise SystemExit(f"Invalid coverage evidence: {error}") from error


if __name__ == "__main__":
    main()
