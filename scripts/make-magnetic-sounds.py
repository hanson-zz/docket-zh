"""合成磁吸接合、松开和充满三种短音。"""
import math
from pathlib import Path
import random
import struct
import wave

out = Path(__file__).resolve().parents[1] / "Resources" / "MagneticSounds"
out.mkdir(exist_ok=True)
rate = 44100
rng = random.Random(43)
for name, notes in {
    "connect": [(0, 380, .023, .5), (.022, 1530, .044, .32), (.023, 2295, .027, .15)],
    "disconnect": [(0, 760, .045, .28), (.035, 430, .043, .24)],
    "complete": [(0, 880, .08, .23), (.095, 1318.5, .09, .24)],
}.items():
    data = bytearray()
    for i in range(int(rate * (.52 if name == "complete" else .28))):
        t = i / rate
        x = 0.
        for start, freq, decay, gain in notes:
            u = t - start
            if u >= 0:
                x += gain * math.exp(-u / decay) * min(1, u * 650) * math.sin(math.tau * freq * u)
        if name != "complete":
            x += rng.uniform(-1, 1) * math.exp(-t * 290) * (.25 if name == "connect" else .09)
        data.extend(struct.pack("<h", int(30000 * x)))
    with wave.open(str(out / f"magnetic-{name}.wav"), "wb") as f:
        f.setparams((1, 2, rate, 0, "NONE", ""))
        f.writeframes(data)
