"""A stand-in Picker for tests/test_follower_process.py (the child imports it by name)."""
import os
from collections import deque


class Picker:
    def __init__(self, on_stage, current_stage, model_name="base", call_model="small", threads=2):
        self.on_stage, self.current_stage = on_stage, current_stage
        self.clock = 0.0
        self.samples = 0
        self.heard = deque(maxlen=40)
        self.dropped = self.skipped = 0
        self.check_seconds = deque([1.5, 2.5], maxlen=20)
        self.scorer = None
        self.load_problem = None
        self._tahajjud = False
        self.calls = []
        self.stage_said = None
        on_stage(None, f"fake picker made ({model_name}, {call_model}, {threads} threads)")

    @property
    def tahajjud(self):
        return self._tahajjud

    @tahajjud.setter
    def tahajjud(self, value):
        self._tahajjud = bool(value)
        self.on_stage(None, f"tahajjud {self._tahajjud}")

    def warm_in_background(self):
        self.scorer = object()

    def reset(self):
        self.calls = ["reset"]
        self.on_stage(None, "reset")

    def announce(self):
        self.on_stage(None, "announce")

    def speaker_on(self):
        self.on_stage(None, "speaker_on")

    def feed(self, samples):
        if len(samples) and int(samples[0]) == 32000:
            os._exit(7)                                   # the test's "the follower died"
        self.samples += len(samples)
        self.clock = round(self.samples / 16000, 3)
        if len(samples) and int(samples[0]) == 111:       # the test's "a stage is heard"
            answer = self.on_stage("latifa-2", "heard in the test")
            self.on_stage(None, f"answer {answer!r}")
            self.heard.append((self.clock, True))
        stage = self.current_stage()
        if stage != self.stage_said:
            self.stage_said = stage
            self.on_stage(None, f"platform {stage}")
