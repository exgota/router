#!/usr/bin/env python3
"""Makes Resources/Tune.m4a, the loop a new user drags between speakers when nothing else is playing.

Four bars of soft electric piano. Notes that ring past the end are carried over to the start, so the loop has no seam.
"""
import math
import pathlib
import struct
import subprocess
import tempfile
import wave

RATE = 44100
BEAT = 60 / 92
LENGTH = round(16 * BEAT * RATE)
CHORDS = [(41, (57, 60, 64, 67)), (40, (55, 59, 62, 67)), (38, (53, 57, 60, 65)), (36, (52, 55, 59, 64))]
# Which chord note is played on each eighth of a bar, and how hard.
PATTERN = [(0, 1.0), (2, 0.55), (3, 0.8), (1, 0.5), (2, 0.85), (3, 0.6), (1, 0.7), (2, 0.45)]

left, right = [0.0] * LENGTH, [0.0] * LENGTH


def play(note, start, loudness, seconds, balance):
    pitch = 440 * 2 ** ((note - 69) / 12)
    step = 2 * math.pi * pitch / RATE
    for index in range(round(seconds * RATE)):
        time = index / RATE
        swell = min(1, index / 180) * math.exp(-time * 3 / seconds)
        ending = min(1, (seconds - time) * 20)
        phase = step * index
        sound = math.sin(phase + 1.1 * math.exp(-time * 7) * math.sin(phase)) + 0.12 * math.exp(-time * 16) * math.sin(4 * phase)
        value = sound * swell * ending * loudness
        place = (start + index) % LENGTH
        left[place] += value * (1 - balance)
        right[place] += value * balance


for bar, (bass, chord) in enumerate(CHORDS):
    beginning = bar * 4 * BEAT
    play(bass, round(beginning * RATE), 0.9, 2.2, 0.5)
    play(bass, round((beginning + 2.5 * BEAT) * RATE), 0.55, 1.2, 0.5)
    for eighth, (index, loudness) in enumerate(PATTERN):
        late = 0.05 * BEAT if eighth % 2 else 0
        play(chord[index], round((beginning + eighth * BEAT / 2 + late) * RATE), 0.6 * loudness, 1.6, 0.35 + 0.1 * index)

peak = max(max(map(abs, left)), max(map(abs, right)))
scale = 10 ** (-9 / 20) / peak * 32767
frames = b"".join(struct.pack("<hh", round(a * scale), round(b * scale)) for a, b in zip(left, right))
output = pathlib.Path(__file__).resolve().parent.parent / "Resources" / "Tune.m4a"
with tempfile.TemporaryDirectory() as folder:
    sound = pathlib.Path(folder) / "tune.wav"
    with wave.open(str(sound), "wb") as file:
        file.setparams((2, 2, RATE, 0, "NONE", ""))
        file.writeframes(frames)
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", sound, output], check=True)
print(output, output.stat().st_size, "bytes,", round(LENGTH / RATE, 2), "s")
