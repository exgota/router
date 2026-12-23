"""What the sound checks share: running the app, reading its panel, measuring sound."""
import json
import os
import signal
import subprocess
import sys
import time

FOLDER = os.getcwd()
CHECK = os.path.join(FOLDER, "audio_route_check")
APPLICATION = os.path.join(FOLDER, "Router.app/Contents/MacOS/Router")
SETTINGS = "com.exgota.router"
LOOPBACK = "BlackHole2ch_UID"
BUILT_IN = "BuiltInSpeakerDevice"
# Far apart: to the meter, the start of one tone is a click that reaches up to its neighbours.
LOW, HIGH = 440, 5000
results = []
children = []


def run(*arguments):
    done = subprocess.run([CHECK, *map(str, arguments)], capture_output=True, text=True, timeout=30)
    if done.returncode:
        raise RuntimeError("%s: %s" % (" ".join(map(str, arguments)), done.stderr.strip()))
    return done.stdout


def start(path, *arguments):
    child = subprocess.Popen([path, *map(str, arguments)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    children.append(child)
    return child


def tone(name, hertz):
    return start(os.path.join(FOLDER, name), "tone", hertz, 150)


def heard():
    """What the loopback received, in dB. The tones play at -12; silence is about -120."""
    levels = json.loads(run("loopback", LOOPBACK, 0.8, LOW, HIGH))
    return levels[str(LOW)], levels[str(HIGH)]


def sent(application, speaker):
    levels = json.loads(run("output", application.pid, speaker, 0.8, LOW, HIGH))
    return levels[str(LOW)], levels[str(HIGH)]


def expect(what, actual, low, high):
    """low and high are the expected levels, or None for silence. Next to a tone that plays, the meter
    itself reads up to -69 for one that does not."""
    def matches(level, expected):
        return level < -60 if expected is None else abs(level - expected) < 2
    passed = matches(actual[0], low) and matches(actual[1], high)
    results.append(passed)
    print("%s  %-58s low %6.1f  high %6.1f" % ("PASS" if passed else "FAIL", what, *actual), flush=True)


def expect_true(what, passed, detail=""):
    results.append(bool(passed))
    print("%s  %-58s %s" % ("PASS" if passed else "FAIL", what, detail), flush=True)


def shown_volume(application, speaker):
    """What an open slider says, from 0 to 200."""
    rows = [line.split("\t") for line in run("panel", application.pid).splitlines()]
    return next(int(row[2].split(" ")[0]) for row in rows if row[1] == NAMES[speaker] + " volume")


def own_volume(speaker, level=None):
    """The speaker's volume in macOS, from 0 to 1. Setting it is what the volume keys do."""
    return float(run("volume", speaker, *([] if level is None else [level])))


def speakers():
    return [line.split("\t") for line in run("speakers").splitlines()]


def default_speaker():
    return next(uid for uid, _, marks in speakers() if "default" in marks)


def open_application(expected):
    application = start(APPLICATION, "--open")
    wait_for(application, expected)
    time.sleep(0.4)
    return application


def wait_for(application, name, seconds=6):
    """Until something with this name is on the panel."""
    for _ in range(int(seconds / 0.15)):
        time.sleep(0.15)
        if name in run("panel", application.pid):
            return
    raise RuntimeError("the panel never showed %s:\n%s" % (name, run("panel", application.pid)))


def row_of(application, name):
    """Which speaker's row an icon is on, by height."""
    rows = [line.split("\t") for line in run("panel", application.pid).splitlines()]
    def middle(row):
        return int(row[3].split(" ")[0].split(",")[1])
    icon = next(middle(row) for row in rows if row[1] == name)
    named = [row for row in rows if row[1] in NAMES.values()]
    return min(named, key=lambda row: abs(middle(row) - icon))[1]


def stop(child):
    child.terminate()
    child.wait(5)


TEST_SPEAKER = "router-test-1"
NAMES = {LOOPBACK: "BlackHole 2ch", BUILT_IN: "MacBook Neo", TEST_SPEAKER: "Test Speaker"}
# GitHub's machines have a virtual speaker instead, whose number at the end differs.
for uid, name, _ in speakers():
    if uid.startswith("AVIODevice"):
        BUILT_IN = uid
        NAMES[uid] = name


class QuietMac:
    """Starts from empty settings and puts everything back afterwards."""

    def __enter__(self):
        if any("AUDIBLE" in marks for _, _, marks in speakers()):
            sys.exit("a speaker is not muted, so nothing is tested")
        self.default = default_speaker()
        self.volume = own_volume(LOOPBACK)
        own_volume(LOOPBACK, 1)
        self.settings = subprocess.run(["defaults", "export", SETTINGS, "-"], capture_output=True).stdout
        subprocess.run(["defaults", "delete", SETTINGS], capture_output=True)

    def __exit__(self, *_):
        for child in children:
            if child.poll() is None:
                child.send_signal(signal.SIGTERM)
        time.sleep(0.5)
        own_volume(LOOPBACK, self.volume)
        if default_speaker() != self.default:
            run("default", self.default)
        subprocess.run(["defaults", "delete", SETTINGS], capture_output=True)
        if self.settings.strip():
            subprocess.run(["defaults", "import", SETTINGS, "-"], input=self.settings)


def finish():
    print("%d of %d passed, default speaker is %s" % (sum(results), len(results), default_speaker()))
    sys.exit(0 if all(results) else 1)
