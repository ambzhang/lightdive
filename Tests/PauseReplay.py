"""Check actual offline endpoints using synthetic speech. No live app actions."""
import array
import os
from pathlib import Path
import re
import subprocess
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / ".build/local-tests"


def speech(directory, text):
    base = directory / "speech.aiff"
    audio = directory / "speech.wav"
    subprocess.run(["say", "-v", "Tingting", "-o", base, text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", base, audio], check=True)
    with wave.open(str(audio)) as f:
        samples = array.array("h", f.readframes(f.getnframes()))
    base.unlink()
    audio.unlink()
    voice = [i for i, sample in enumerate(samples) if abs(sample) > 200]
    if not voice:
        raise RuntimeError("No audio from macOS Tingting")
    return samples[voice[0]:voice[-1]+1].tobytes()


def run(paths, expected, seconds=None):
    environment = dict(os.environ)
    environment.pop("LIGHTDIVE_REPLAY_PAUSE", None)
    if seconds is not None:
        environment["LIGHTDIVE_REPLAY_PAUSE"] = str(seconds)
    output = subprocess.check_output([BINARY, "--replay", *paths], env=environment, text=True)
    print(output, end="")
    for path, phrases in zip(paths, expected):
        results = [re.sub(r"[\s，,。]", "", line.split(" · ")[1])
                   for line in output.splitlines() if line.startswith(path.name + " · ")]
        if results != phrases:
            raise AssertionError((path.name, seconds, results, phrases))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        pieces = {s: speech(folder, s) for s in ["打开", "微信", "给小明发消息", "说你好", "点击", "加号"]}
        tests = [("打开", "微信", 650), ("给小明发消息", "说你好", 1200),
                 ("点击", "加号", 950), ("打开", "微信", 2100)]
        paths = []
        for i, (first, last, ms) in enumerate(tests):
            paths.append(folder / f"gap{i}.wav")
            with wave.open(str(paths[-1]), "wb") as out:
                out.setparams((1, 2, 16000, 0, "NONE", ""))
                out.writeframes(bytes(32*150) + pieces[first] + bytes(32*ms) + pieces[last] + bytes(32*60))
        run(paths, [["打开微信"], ["给小明发消息说你好"], ["点击加号"], ["打开", "微信"]])
        run([paths[1], paths[-1]], [["给小明发消息", "说你好"], ["打开", "微信"]], 0.6)
        run(paths[-1:], [["打开微信"]], 3.0)
        print("PASS adjustable pause replay")
