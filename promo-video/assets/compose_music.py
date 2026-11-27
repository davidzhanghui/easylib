"""Original warm editorial score for EasyLib (轻阅) promo film.
42.0s, 96 BPM (beat = 0.625s, bar = 2.5s), G major, standard library + FFmpeg only.
Instruments: warm Rhodes-like electric piano, nylon pluck arpeggio, soft upright bass, brushed percussion.
Seeded deterministically for full reproducibility.
"""
import array
import math
import random
import shutil
import subprocess
import sys
import wave
from pathlib import Path

RATE = 48000
DURATION = 42.0
N = int(RATE * DURATION)
BEAT = 0.625  # 96 BPM

left = array.array("f", [0.0]) * N
right = array.array("f", [0.0]) * N
rng = random.Random(20261127)


def hz(midi: int) -> float:
    return 440.0 * (2.0 ** ((midi - 69) / 12.0))


def add_note(start: float, dur: float, midi: int, amp: float, kind: str = "epiano", pan: float = 0.0):
    off = int(round(start * RATE))
    if off >= N:
        return
    count = min(int(round(dur * RATE)), N - off)
    if count <= 0:
        return
    freq = hz(midi)
    lg = math.sqrt((1.0 - pan) * 0.5)
    rg = math.sqrt((1.0 + pan) * 0.5)
    two_pi_f = 2.0 * math.pi * freq

    for j in range(count):
        t = j / RATE
        p = two_pi_f * t
        if kind == "pad":
            env = min(1.0, t / 0.35) * min(1.0, max(0.0, (dur - t) / 0.55))
            v = (math.sin(p) + 0.16 * math.sin(2.0 * p + 0.2) + 0.06 * math.sin(3.0 * p)) * env * amp
        elif kind == "bass":
            env = min(1.0, t / 0.015) * math.exp(-2.8 * t) * min(1.0, max(0.0, (dur - t) / 0.08))
            v = (math.sin(p) + 0.22 * math.sin(2.0 * p) * math.exp(-4.0 * t)) * env * amp
        elif kind == "pluck":
            env = min(1.0, t / 0.004) * math.exp(-5.4 * t) * min(1.0, max(0.0, (dur - t) / 0.06))
            v = (
                math.sin(p)
                + 0.34 * math.sin(2.0 * p) * math.exp(-7.0 * t)
                + 0.14 * math.sin(3.0 * p) * math.exp(-11.0 * t)
            ) * env * amp
        else:  # warm epiano (Rhodes bell + body)
            env = min(1.0, t / 0.008) * math.exp(-2.2 * t) * min(1.0, max(0.0, (dur - t) / 0.12))
            tine = 0.18 * math.sin(4.0 * p) * math.exp(-16.0 * t)
            v = (math.sin(p) + 0.24 * math.sin(2.0 * p) * math.exp(-4.5 * t) + tine) * env * amp
        left[off + j] += v * lg
        right[off + j] += v * rg


# Gmaj9 -> Em9 -> Cmaj9 -> D6/9 (warm editorial reading progression)
CHORDS = [
    [43, 55, 59, 62, 66, 69],  # Gmaj9
    [40, 52, 55, 59, 62, 66],  # Em9
    [48, 55, 60, 64, 67, 71],  # Cmaj9
    [50, 57, 62, 66, 69, 71],  # D6/9
]

# 16 bars of 2.5s = 40.0s, plus 2.0s resolving tail -> 42.0s total
for bar in range(16):
    t0 = bar * (BEAT * 4.0)
    chord = CHORDS[bar % 4]

    # Section dynamics mapped to shots:
    # 0-6s opening (bars 0-1): gentle epiano & pad
    # 6-21s bookshelf & themes (bars 2-7): full warmth + pluck + soft rhythm
    # 21-29s annotations closeup (bars 8-10): pull back rhythm for reading calm
    # 29-36.5s analytics lift (bars 11-14): bright melody + steady groove
    # 36.5-42s outro resolve (bar 15 + tail): harmonic cadence
    is_opening = bar < 2
    is_closeup = 8 <= bar <= 10
    is_outro = bar >= 15

    # Warm pad bed
    pad_amp = 0.020 if is_closeup else 0.028
    for idx, n in enumerate(chord[1:5]):
        add_note(t0, 2.75, n, pad_amp, "pad", (idx - 1.5) * 0.28)

    # Rolled electric piano chord at bar start
    ep_amp = 0.075 if not is_closeup else 0.055
    for idx, n in enumerate(chord[1:5]):
        add_note(t0 + idx * 0.045, 2.3, n, ep_amp, "epiano", -0.22 + idx * 0.15)

    # Secondary gentle chord hit on beat 3 (t0 + 1.25s)
    if not is_outro:
        for idx, n in enumerate(chord[2:5]):
            add_note(t0 + BEAT * 2.0 + idx * 0.03, 1.35, n, ep_amp * 0.62, "epiano", 0.25 - idx * 0.14)

    # Nylon pluck melody motif
    if not is_opening and not is_outro:
        pattern = [0, 2, 4, 3, 5, 4, 2, 3] if bar % 2 == 0 else [1, 3, 5, 4, 2, 3, 4, 5]
        active_steps = [0, 2, 5, 6] if is_closeup else [0, 1, 3, 4, 6, 7]
        for step in active_steps:
            note = chord[1 + (pattern[step] % 5)] + 12
            amp = 0.058 if is_closeup else (0.078 if step % 2 == 0 else 0.054)
            add_note(t0 + step * (BEAT * 0.5), 0.95, note, amp, "pluck", -0.32 if step % 2 == 0 else 0.34)

    # Upright soft bass
    if bar >= 2 and not is_outro:
        bass_amp = 0.11 if is_closeup else 0.15
        add_note(t0, 0.9, chord[0], bass_amp, "bass", 0.0)
        if not is_closeup:
            add_note(t0 + BEAT * 1.5, 0.65, chord[0] + 7, bass_amp * 0.72, "bass", -0.05)
            add_note(t0 + BEAT * 2.5, 0.85, chord[0], bass_amp * 0.88, "bass", 0.05)

# Soft brushed rhythm (bars 2..7 and 11..14)
for beat in range(int(DURATION / BEAT)):
    t0 = beat * BEAT
    bar = beat // 4
    if not ((2 <= bar <= 7) or (11 <= bar <= 14)):
        continue
    off = int(round(t0 * RATE))
    # Soft muffled kick on beats 0 and 2
    if beat % 2 == 0:
        for j in range(min(int(0.18 * RATE), N - off)):
            t = j / RATE
            phase = 2.0 * math.pi * (46.0 * t + 42.0 * 0.028 * (1.0 - math.exp(-t / 0.028)))
            v = 0.15 * math.sin(phase) * math.exp(-19.0 * t) * min(1.0, t / 0.002)
            left[off + j] += v * 0.707
            right[off + j] += v * 0.707
    else:
        # Brushed rim/snare on beats 1 and 3
        for j in range(min(int(0.10 * RATE), N - off)):
            t = j / RATE
            v = (rng.uniform(-1.0, 1.0) * 0.036 + math.sin(2.0 * math.pi * 210.0 * t) * 0.015) * math.exp(-34.0 * t)
            left[off + j] += v * 0.74
            right[off + j] += v * 0.66
    # Delicate stereo shaker on eighth notes
    for sub in range(2):
        pos = off + int(round(sub * BEAT * 0.5 * RATE))
        prev = 0.0
        for j in range(min(int(0.04 * RATE), N - pos)):
            t = j / RATE
            x = rng.uniform(-1.0, 1.0)
            v = (x - prev) * 0.010 * math.exp(-72.0 * t)
            prev = x
            left[pos + j] += v * (0.85 if sub == 0 else 0.45)
            right[pos + j] += v * (0.45 if sub == 0 else 0.85)

# Outro luminous Gmaj9 cadence (37.5s -> 42.0s)
for t_off, n in [(37.5, 67), (37.8125, 71), (38.125, 74), (38.4375, 78), (38.75, 79)]:
    add_note(t_off, 3.0, n, 0.088, "epiano", 0.08)
for idx, n in enumerate([43, 55, 59, 62, 66, 71]):
    add_note(38.75 + idx * 0.035, 3.2, n, 0.045 if idx > 0 else 0.12, "pad" if idx > 0 else "bass", (idx - 2.5) * 0.18)

out_dir = Path(__file__).resolve().parent
raw_path = out_dir / "music-raw.wav"
final_path = out_dir / "music.wav"

pcm = array.array("h")
for i in range(N):
    t = i / RATE
    env = min(1.0, t / 0.06) * min(1.0, max(0.0, (DURATION - t) / 1.1))
    l = max(-0.98, min(0.98, left[i] * env))
    r = max(-0.98, min(0.98, right[i] * env))
    pcm.append(int(l * 32767))
    pcm.append(int(r * 32767))
if sys.byteorder != "little":
    pcm.byteswap()

with wave.open(str(raw_path), "wb") as wf:
    wf.setnchannels(2)
    wf.setsampwidth(2)
    wf.setframerate(RATE)
    wf.writeframes(pcm.tobytes())

if not shutil.which("ffmpeg"):
    raise RuntimeError("ffmpeg not found")
subprocess.run(
    [
        "ffmpeg", "-y", "-v", "error",
        "-i", str(raw_path),
        "-af", "loudnorm=I=-18.0:TP=-2.0:LRA=8",
        "-ar", str(RATE),
        str(final_path),
    ],
    check=True,
)
raw_path.unlink(missing_ok=True)
print("MUSIC_SYNTH_OK", final_path)
