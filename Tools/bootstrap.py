#!/usr/bin/env python3
"""Rebuild the native Intel dependencies from pinned upstream npm source archives."""
import concurrent.futures
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess

root = Path(__file__).resolve().parent.parent
os.chdir(root)
cache = Path(".build/deps")
cache.mkdir(parents=True, exist_ok=True)


def unpack(package, version, sha, *members):
    archive = cache / f"{package}-{version}.tgz"
    if not archive.exists():
        url = f"https://registry.npmjs.org/{package}/-/{archive.name}"
        subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--proto", "=https", url, "-o", str(archive)], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != sha:
        raise SystemExit(f"Checksum mismatch: {archive}. Remove this cached archive and retry.")
    dest = cache / sha
    dest.mkdir(exist_ok=True)
    subprocess.run(["tar", "-xzf", archive, "-C", dest, *members], check=True)
    return dest / "package"


sherpa = unpack("sherpa-onnx-darwin-x64", "2.0.4",
                "59357df99ecbb1ce6a665fd6e848ef8c73336e7c934e8b0078b64dbe2f5df05f",
                "package/libonnxruntime.dylib", "package/libsherpa-onnx-c-api.dylib")
for lib in sherpa.glob("*.dylib"):
    shutil.copy2(lib, Path("Vendor/Sherpa") / lib.name)

source = unpack("llama.rn", "0.13.0",
                "1426d0b77a55c794805aceccf9b8f9d26c9180e04b01e908dc55158ad93dd3de",
                "package/vendor/llama.cpp") / "vendor/llama.cpp"
out = cache / "objects"
out.mkdir(exist_ok=True)
planner = Path("Vendor/Planner")
for directory in ("include", "ggml/include"):
    shutil.copytree(source / directory, planner / "include", dirs_exist_ok=True)

# Build a Qwen2-only model factory in the cache. Keep upstream sources unmodified.
model = (source / "src/llama-model.cpp").read_text()
for signature, body in [
    ("static llama_model * llama_model_mapping(", """
    if (arch == LLM_ARCH_QWEN2) return new llama_model_qwen2(params);
    throw std::runtime_error("Expected Qwen2 architecture");"""),
    ("llama_dflash_variant llama_model_dflash_variant(", " return LLAMA_DFLASH_VARIANT_NONE;")]:
    start = model.index("{", model.index(signature)) + 1
    model = model[:start] + body + model[model.index("\n}", start):]
reduced = out / "model.cpp"
reduced.write_text(model)
units = [source / "src" / f for f in re.findall(r"^    ([a-z0-9_-]+\.cpp)$",
         (source / "src/CMakeLists.txt").read_text(), re.MULTILINE) if f != "llama-model.cpp"]
units += [reduced, source / "src/models/qwen2.cpp"]
cpu = source / "ggml/src/ggml-cpu"
for directory in (cpu.parent, cpu, cpu / "arch/x86", cpu / "amx", cpu / "tiled"):
    units.extend(sorted(p for p in directory.iterdir() if p.suffix in (".cpp", ".c") and p.name != "cpu-feats.cpp"))
flags = ["-target", "x86_64-apple-macos14.0", "-DNDEBUG", "-DGGML_USE_CPU", "-fvisibility=hidden",
         "-fno-math-errno", "-O2"]
flags += ["-I" + str(source / folder) for folder in
          ("include", "src", "ggml/include", "ggml/src", "ggml/src/ggml-cpu", "ggml/src/ggml-cpu/arch/x86")]


def compile_unit(pair):
    index, unit = pair
    obj = out / f"{index}-{unit.name}.o"
    cc = ["clang++", "-std=c++17"] if unit.suffix == ".cpp" else ["clang", "-std=gnu17"]
    subprocess.run(cc + flags + ["-c", unit, "-o", obj], check=True)
    return obj


with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
    objects = list(pool.map(compile_unit, enumerate(units)))
subprocess.run(["xcrun", "libtool", "-static", "-o", planner / "libQwen.a", *objects], check=True)
print("Intel runtime ready.")
