"""The follower's sequence decoder (v3): where the Zikr is now, decided from
everything heard so far against the Zikr's fixed script.

THE MODEL
---------
An explicit-duration hidden semi-Markov model, filtered online. The hidden
state is (level, stage, age):

  stage   "before" (no Zikr yet: waiting, a Bayan), "opening" (the opening
          recitations, one macro-state), then the called stages in order:
          latifa-1 .. latifa-7, raabta (the return to the 1st Latifa), the six
          Muraqabat, shajra, and "after" (the Zikr over: nothing more is called).
  age     whole seconds since the stage began (0 .. AGES-1; the last bin
          holds everything older). A hypothesis "(stage, start time)" is the
          cell (stage, now - start): every start time is kept at one-second
          resolution (an exact forward filter - a beam with nothing pruned,
          merged at one second). An unknown start (joined late, no opening
          heard) is mass spread over the ages by the stage's age distribution.
  level   what along this path has been heard:
            0  nothing since an unknown start (joined late; the "already
               under way" share of a fresh start; before the Zikr),
            1  one call whose words named its stage, since an unknown start,
            2  confirmed (two such calls, or an opening event / a host's cue
               agreeing), but the stage now was entered by a call not heard,
            3  confirmed, and the stage now was entered by a call heard (a
               burst, an opening event, a host's cue).
          Only level-3 mass is ever shown: nothing is shown on less than two
          named calls after an unknown start (a Bayan's loud words never
          confirm a guess), and no stage is shown that only time (a call not
          heard) put there.

Every second each stage may end, with the hazard of its duration density
(per stage family and session type: a broadened log-normal mixed with a
small uniform floor, fitted by fit_durations.py). A stage that ends is
followed by the next stage's call: heard as a burst (1 - p_miss) or not
(p_miss; while the sound is digital zero or lost, part of the hazard goes on
with every call unheard - silence_call). A second with no burst says "no
call was heard now": the paths that needed one lose weight, which is how a
missed call comes to be believed - never by a minimum gap. A burst is not a
call (likelihood 1, the reference), the call of the stage after the path's
stage (its likelihood ratio: P(call) against its training prior x the
identity factor of that stage, over the rate of non-call bursts, x the
hazard), or the current stage's call said again (a repeat: likely only in
the seconds after the call). Stages already passed are never rivals: a burst
is compared only as the next call of each path or a repeat of its stage.
Before and after the Zikr and in the opening, talk and recitation often
sound like calls: there "not a call" weighs (1 - talk_calllike) + talk_calllike
x the burst's call likelihood ratio, so many loud words before the Zikr
count against a guess that the Zikr is under way, unheard.

Opening events (opening.py) and typed cues / platform changes are soft
evidence: the named stage began at the event's time (opening) or within
[t_seen-150, t_seen-2] s (cues), each weighed by its confidence.

15 November review changes: an opening's first recitation not yet confirmed
by the next one (confirmed=False) is believed but not heard (level 0) and
shown only on the detector's own decision (found=True); a retraction
(retract=True) puts the opening - and, retracted after its 1st Latifa, that
1st Latifa - back on "before". The opening's end not reported leaves the 1st
Latifa believed but not heard (level 2): never shown on time alone; an
opening heard reports its own end, an opening not heard (a join, an
unconfirmed first recitation) ends on a burst naming the 1st Latifa, and
"before" enters the 1st Latifa on such a burst (the opening unheard) as a
first named call. A start from the platform's "latifa-1" believes both the
1st Latifa and the return; a start from the platform asks about every stage
until a stage is shown from what is heard. No stage is shown with more than
max_unheard_show calls between it and the furthest stage a heard call named
(or the platform showed). A refused stage stays refused until the platform
is at it or past it.

What is shown: the most likely stage now, once P(it, level 3) >= theta
(theta_early on a burst's early 3-s evidence, theta_open on opening events,
theta_tick when only time moved, theta_join until the first stage after a
start nothing anchored - no opening event, typed cue or platform stage; after
a join one named call may count, past theta_join1), and only if it is past
the stage shown: never backward, never a stage already over, never a hard
minimum gap. on_change(stage, why) is told; when it returns False (the relay
refused the stage as behind) the decoder waits for the platform (platform()).

EVENTS (the contract between the follower's modules; extra fields allowed)
--------------------------------------------------------------------------
  opening event: dict(kind="opening", t=<when the recitation began>,
      at=<when decided>, stage=<one of OPENING or "latifa-1">, conf=<0..1>,
      why=<text>)
  BurstEvidence: dict(kind="burst", id=<burst id>, t=<burst start>,
      at=<when computed>, early=<bool: from the 3-s clip>, p_call=<0..1,
      calibrated, without timing>, loglik=<stage -> calibrated
      log-likelihood that the burst is that stage's call, for the stages
      scored; "raabta" shares latifa-1's phrases>, scores=<raw phrase
      scores>, peak, over, voiced, dur; optional prior=<the share of calls
      p_call was calibrated under, default params["evidence_prior"]>).
      The final evidence of a burst id replaces its early evidence.
  loglik is used up to a constant per burst: the decoder compares the
  stages scored among themselves (a softmax over the distinct stages scored,
  with params["identity_floor"] of it spread evenly - an identity can be read
  wrong however clear it looked - and never above params["identity_cap"]
  times a stage's uniform share); a stage it needs that was not scored gets
  params["unscored"]. (evidence.py's loglik = log identity + log n and its
  llr_call = logit(p_call) - logit(prior) mean exactly this.) candidates()
  asks for at most max_candidates stages (max_candidates_unsure while less
  than half the belief is confirmed).

API
---
  Decoder(params, tahajjud, on_change); start(t, known_stage=None,
  joined_late=False); opening(ev); burst(ev); typed(t_seen, stage);
  platform(t, stage); silence(t0, t1, kind="zero"|"loss"); tick(t);
  candidates(t) -> stages worth scoring for a burst now; shown();
  belief() -> [(stage, prob)]; set_tahajjud(flag).

Every time is the follower's clock (seconds of sound fed). Evidence may
arrive late (a burst's clip is scored seconds after the burst began): the
decoder keeps the last HORIZON seconds open and applies each event at its
own time. Server code: numpy and the standard library only; siblings are
imported by plain name (on the server these files sit in relay/).
"""
from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np

from stages import CALLED, LATIFAS, MURAQABAT, OPENING, RETURN, platform_id

BEFORE, OPEN, AFTER = "before", "opening", "after"
STATES = [BEFORE, OPEN] + list(CALLED) + [AFTER]  # 18: the decoder's stages in order
NS = len(STATES)
IDX = {s: i for i, s in enumerate(STATES)}
I_BEFORE, I_OPEN, I_L1, I_RETURN, I_SHAJRA, I_AFTER = 0, 1, IDX["latifa-1"], IDX[RETURN], IDX["shajra"], IDX[AFTER]
LEVELS = 4                                      # see the module's docstring
SHOWN_LEVEL = 3
UP = (1, 3, 3, 3)                               # the level after the next call heard
UNNAMED = (0, 1, 3, 3)                          # ... heard, but its words did not name the stage
SAID_AGAIN = (1, 1, 3, 3)                       # ... after the stage's own call heard again (no new confirmation)
DOWN = (0, 1, 2, 2)                             # the level after a call not heard
AGES = 640                                      # seconds of age kept (the last bin holds older)
HORIZON = 45                                    # seconds of the past kept open for late evidence
PARAMS_DIR = Path(__file__).resolve().parent / "params"

# Typical start of each opening recitation after the Tasbih's (truth, 8 openings): an
# opening event for a later recitation dates the opening this far back.
OPENING_OFFSET = {"tasbih": 0, "istighfar": 7, "shahadah": 11, "taawwudh": 16, "basmalah": 19}

ORDINAL = {1: "1st", 2: "2nd", 3: "3rd", 4: "4th", 5: "5th", 6: "6th", 7: "7th"}
NAMES = {"ahadiyat": "Muraqaba Ahadiyat", "maiyyat": "Muraqaba Maiyyat", "aqrabiyyat": "Muraqaba Aqrabiyyat",
         "sair-kaaba": "Muraqaba Sair-e-Kaaba", "rauza-athar": "Muraqaba Rauza-e-Athar",
         "masjid-nabawi": "Muraqaba Masjid-e-Nabawi", "shajra": "the Shajra", RETURN: "the return to the 1st Latifa",
         "tasbih": "the Tasbih", "istighfar": "the Istighfar", "shahadah": "the Shahadah",
         "taawwudh": "the Ta'awwudh", "basmalah": "the Basmalah", BEFORE: "before the Zikr", OPEN: "the opening",
         AFTER: "after the Zikr"}

# Used when a params file leaves a value out (and by the tests): the values
# fit_durations.py fitted on all 11 sessions (15 Nov), rounded; the per-stage
# medians it also fits are left to the params files. fit_durations.py writes
# params/durations-all.json (live) and -loso-<key>.json (the bench, honestly).
DEFAULTS: dict = {
    "durations": {
        "daily": {"opening": {"median": 23.8, "sigma": 0.21}, "latifa-1": {"median": 220.0, "sigma": 0.22},
                  "latifa": {"median": 208.0, "sigma": 0.29}, "raabta": {"median": 44.0, "sigma": 0.38},
                  "muraqaba": {"median": 141.4, "sigma": 0.28}, "shajra": {"median": 44.6, "sigma": 0.32}},
        "tahajjud": {"opening": {"median": 30.4, "sigma": 0.19}, "latifa-1": {"median": 130.8, "sigma": 0.22},
                     "latifa": {"median": 190.8, "sigma": 0.24}, "raabta": {"median": 137.9, "sigma": 0.43},
                     "muraqaba": {"median": 147.7, "sigma": 0.28}, "shajra": {"median": 60.3, "sigma": 0.29}},
    },
    "stage_medians": {},          # optional per-stage medians (shrunk to the family's), by session type
    "floor": 0.01,                # the uniform floor's share of a duration density ...
    "floor_range": [5.0, 900.0],  # ... over these seconds
    "opening_floor_hi": 120.0,    # (the opening's floor ends here)
    "tail_hazard": 0.01,          # per second, in the last age bin
    "p_miss": 0.05,               # a call not heard as a burst, sound present (fitted: never under 0.05)
    "p_miss_open": 0.3,           # the opening's end not reported (opening.py's level rule found 8 of 8)
    "silence_call": {"zero": 0.3, "loss": 0.9},  # share of the hazard that goes on, unheard, in zero / lost sound
    "silence_call_unconfirmed": 1.0,             # ... for a path not yet confirmed (levels 0-1)
    "silence_unconfirmed_zero": "sound",         # ... except in the room's own zero: weighed as in sound
    "start_rate": 2e-5,           # per second: the Zikr began unheard (no opening event)
    "noncall_rate": 0.0042,       # gated non-call bursts per second in the Zikr
    "repeat": {"early_rate": 0.06, "early_s": 6.0, "late_rate": 0.0005},  # a stage's call said again
    "unscored": 0.1,              # identity factor of a stage the burst was not scored for
    "max_candidates": 4,          # stages scored for a burst at most: 4 = 1.5-1.6 s at the server (calibration) ...
    "max_candidates_unsure": 14,  # ... while less than half the belief is confirmed (after a join): every stage, 2.8 s
    "identity_names": 1.5,        # an identity factor this high names the stage (confirms a path not yet confirmed)
    "talk_calllike": 0.5,         # share of the bursts before/after the Zikr and in the opening that sound like calls
    "talk_calllike_quiet": 0.03,  # ... when the room's talk readings heard no talk (silence, the Zikr's chant)
    "room": {"p_talk": {}, "alpha": 0.3, "bound": 2.3},  # P(talk | before / Lataif) by session type (fit_room.py); {}: unused
    "heard_min_pcall": 0.4,       # a burst under this P(call) at both checks is never a call heard (level 3)
    # A burst's early check shows a stage only if its P(call) is at least this: never on a first reading
    # that holds the burst more likely not a call. Its final check, 2 s later, decides then (12 December:
    # 0.3 s of voice, P(call) 0.44 at 3 s and 0.17 at 5 s, showed the 6th Latifa 37 s before its call, and
    # the call itself was then taken for the 7th's).
    "early_min_pcall": 0.5,
    "final_min_pcall": 0.0,       # ... its final check
    "identity_floor": 0.1,        # share of an identity's softmax spread evenly (a call read wrong)
    "identity_cap": 5.0,          # an identity never multiplies a call's odds by more than this (many stages scored)
    "p_call_clip": [0.02, 0.98],  # P(call) is never trusted beyond these
    "evidence_prior": 0.5,        # the share of calls p_call was calibrated under (when the event gives none)
    "pool": {"daily": 0.02, "tahajjud": 0.2, "joined_late": 0.9, "known": 0.85,
             "unknown": 0.5},     # the picker's start: it never knows whether the Zikr is under way
    "typed": {"lo": 2.0, "hi": 150.0, "late": 0.2, "early": 0.05, "next": 0.3, "next_age": 90.0, "other": 0.01,
              "outside": 0.001, "trust": 0.5},
    "latifa1_spread": {"now": 0.6, "max_age": 120.0},  # a 1st Latifa heard with no opening before it
    "theta": 0.9, "theta_early": 0.85, "theta_open": 0.8, "theta_join": 0.85, "theta_tick": 0.95,
    "theta_join1": 0.97,          # after a join, one very clear named call may be enough (above 1: never)
    "theta_unanchored": 0.99,     # the first stage of a session no opening event, cue or platform anchored
    "refused_wait": 60.0,
    # Review fixes (15 Nov):
    "opening_unheard_rate": 2e-5,  # per second: the Zikr began with its opening unheard (the relay joined at the
                                   # 1st Latifa, the opening not in the feed); a burst naming the 1st Latifa then
                                   # enters it from "before" (as a first named call: level 1, never shown on that alone)
    "max_unheard_show": 2,         # a stage is never shown on a call or on time with more calls than this not heard
                                   # since the stage shown (bench: 2 at most), unless the call was checked against
                                   # every stage and named this one clearly (identity_wide)
    "identity_wide": 0.9,
}


def merged(params: dict | None) -> dict:
    """DEFAULTS overlaid with `params` (two levels of dicts deep)."""
    out = json.loads(json.dumps(DEFAULTS))
    for key, value in (params or {}).items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            for k2, v2 in value.items():
                if isinstance(v2, dict) and isinstance(out[key].get(k2), dict):
                    out[key][k2] = {**out[key][k2], **v2}
                else:
                    out[key][k2] = v2
        else:
            out[key] = value
    return out


def load_params(held_out: str | None = None, folder: str | Path | None = None, name: str = "durations") -> dict:
    """params/<name>-all.json, or the one fitted without session `held_out`
    (params/<name>-loso-<key>.json); DEFAULTS when there is no file."""
    folder = Path(folder) if folder else PARAMS_DIR
    path = folder / (f"{name}-loso-{held_out}.json" if held_out else f"{name}-all.json")
    if not path.exists():
        return merged(None)
    with open(path, encoding="utf-8") as f:
        return merged(json.load(f))


def family(stage: str) -> str | None:
    """The duration family of a decoder stage (None: before, after)."""
    if stage == OPEN:
        return "opening"
    if stage == "latifa-1":
        return "latifa-1"
    if stage in LATIFAS:
        return "latifa"
    if stage == RETURN:
        return "raabta"
    if stage in MURAQABAT:
        return "muraqaba"
    if stage == "shajra":
        return "shajra"
    return None


def describe(stage: str | None) -> str:
    if stage is None:
        return "nothing"
    if stage in LATIFAS:
        return f"the {ORDINAL[int(stage.split('-')[1])]} Latifa"
    return NAMES.get(stage, stage)


_ERF = np.vectorize(math.erf, otypes=[float])


def duration_pmf(median: float, sigma: float, floor: float, lo: float, hi: float, n: int) -> np.ndarray:
    """P(the stage lasts [d, d+1) s) for d = 0 .. n-1: a log-normal (median,
    sigma) mixed with a uniform floor over [lo, hi]."""
    edges = np.arange(n + 1, dtype=float)
    z = (np.log(np.maximum(edges, 1e-6)) - math.log(median)) / (max(sigma, 1e-3) * math.sqrt(2))
    cdf = 0.5 * (1 + _ERF(z))
    cdf[0] = 0.0
    lognormal = np.diff(cdf)
    uniform = np.clip(np.minimum(edges[1:], hi) - np.maximum(edges[:-1], lo), 0, None) / max(hi - lo, 1.0)
    return (1 - floor) * lognormal + floor * uniform


def hazard_from_pmf(pmf: np.ndarray, ages: int, tail: float) -> tuple[np.ndarray, np.ndarray]:
    """The per-second hazard at each age (the last bin: at least `tail`) and
    the survival S(a) = P(lasts >= a), from a pmf over at least `ages` seconds."""
    surv = 1.0 - np.concatenate([[0.0], np.cumsum(pmf)])[:ages]
    surv = np.maximum(surv, 1e-12)
    h = np.clip(pmf[:ages] / surv, 0.0, 1.0)
    h[-1] = max(tail, h[-2] if ages > 1 else tail)
    return h, surv


def decide(probs: np.ndarray, shown_index: int, theta: float) -> int | None:
    """The stage to show, or None: the most likely stage now, if it is a
    called stage past `shown_index` and probs[s] = P(the stage now is s,
    level 3) >= theta. ("s or later" is not enough: a stage whose call has
    passed already is never shown.)"""
    s = int(np.argmax(probs))
    if I_L1 <= s <= I_SHAJRA and s > shown_index and probs[s] >= theta:
        return s
    return None


def relevel(x: np.ndarray, mapping: tuple) -> np.ndarray:
    """Mass x (LEVELS, ...) moved to the levels `mapping` gives."""
    out = np.zeros_like(x)
    for level, to in enumerate(mapping):
        out[to] += x[level]
    return out


class Decoder:
    """See the module's docstring. Not thread-safe: the picker calls it from one thread."""

    def __init__(self, params: dict | None, tahajjud: bool, on_change, trace: bool = False) -> None:
        self.params = merged(params)
        self.on_change = on_change
        self.tahajjud = bool(tahajjud)
        self.trace: list | None = [] if trace else None
        self.log: list = []                       # (t, line): what the decoder decided and why
        self._tables()
        self.started = False
        self.g0 = None                            # the grid at second t0 (every event before t0 applied)
        self.t0 = 0
        self.now = 0.0
        self.cur = None                           # the grid at second cur_t
        self.cur_t = None
        self.dirty = True
        self.events: dict[int, list] = {}         # second -> [event, ...] (opening, cue, burst)
        self.bursts: dict = {}                    # burst id -> (second, event)
        self.silent: list = []                    # [a, b, kind]: seconds a .. b-1 had no sound
        self.seq = 0
        self.shown_stage: str | None = None       # the decoder's stage id ("raabta" for the return)
        self.shown_index = I_BEFORE
        self.open_pos = -1                        # the furthest opening recitation shown
        self.heard_at: dict = {}                  # stage -> burst time of the call it was shown on
        self.unknown_start = False                # theta_join until a stage is shown or an event anchors the session
        self.unanchored = False                   # no opening event, typed cue or platform stage seen since the start
        self.joined = False                       # started as joined late (theta_join1 may apply)
        self.blocked = None                       # (index, until): refused by the relay
        self.last_cue: dict = {}                  # stage -> t of the last typed cue (platform dedupe)
        self.room_acc = 0.0                       # the room's talk evidence so far (log, bounded: _room_step)
        self.named_upto = I_BEFORE                # the furthest stage a heard call named (P(call), identity >= 0.5)
        self.fresh_known = False                  # started from the platform's stage, nothing shown from evidence since

    # MARK: - tables

    def set_tahajjud(self, flag: bool) -> None:
        """The session type changed: the duration densities change, the belief stays."""
        if bool(flag) != self.tahajjud:
            self.tahajjud = bool(flag)
            self._tables()
            self.dirty = True

    def _tables(self) -> None:
        p = self.params
        kind = "tahajjud" if self.tahajjud else "daily"
        lo, hi = p["floor_range"]
        ext = max(AGES + 2, int(hi) + 2)
        self.H = np.zeros((NS, AGES))
        self.S = np.ones((NS, AGES))
        self.mean_len = np.zeros(NS)
        medians = (p.get("stage_medians") or {}).get(kind, {})
        for k, stage in enumerate(STATES):
            fam = family(stage)
            if fam is None:
                continue
            spec = dict(p["durations"][kind][fam])
            if stage in medians:
                spec["median"] = medians[stage]
            top = min(hi, p["opening_floor_hi"]) if fam == "opening" else hi   # the opening is never minutes long
            pmf = duration_pmf(spec["median"], spec["sigma"], spec.get("floor", p["floor"]), lo, top, ext)
            self.H[k], self.S[k] = hazard_from_pmf(pmf, AGES, p["tail_hazard"])
            self.mean_len[k] = float(np.sum(1.0 - np.cumsum(pmf)))
        self.H[I_BEFORE] = p["start_rate"]
        pm = np.full(NS, float(p["p_miss"]))
        pm[I_BEFORE], pm[I_OPEN], pm[I_SHAJRA], pm[I_AFTER] = 1.0, float(p["p_miss_open"]), 1.0, 1.0
        self.PM = pm
        self.KEEP = 1.0 - self.H
        self.MOVE = self.H * pm[:, None]
        self.ADV = self.H * (1.0 - pm)[:, None]
        # In sound that is zero or lost a stage still ends, its call unheard, at q x its hazard
        # (the rest waits: the leader's mic is off between calls). A path not yet confirmed
        # (levels 0-1: "the Zikr may be under way unheard") runs at its full rate in lost
        # sound. In the room's own digital zero ("zero": Paltalk sends nothing while no mic is
        # open - a call opens one) such a guess is weighed as in sound: a call it needed and
        # that did not come counts against it, so a guess that the Zikr is under way does not
        # outlive a long silence before the Zikr (silence_unconfirmed_zero: "sound").
        q_new = float(p["silence_call_unconfirmed"])
        self.SILENT = {}
        for name, q in p["silence_call"].items():
            qs = np.array([q_new, q_new, q, q])[:, None, None]
            keep, move = 1.0 - self.H[None] * qs, self.H[None] * qs
            if name == "zero" and p.get("silence_unconfirmed_zero") == "sound":
                keep = np.concatenate([np.repeat(self.KEEP[None], 2, 0), keep[2:]], axis=0)
                move = np.concatenate([np.repeat(self.MOVE[None], 2, 0), move[2:]], axis=0)
            self.SILENT[name] = (keep, move)
        rep = p["repeat"]
        ages = np.arange(AGES, dtype=float)
        self.RHO = np.where(ages < rep["early_s"], rep["early_rate"], rep["late_rate"])
        cue = p["typed"]
        self.CUE_OWN = np.where((ages >= cue["lo"]) & (ages <= cue["hi"]), 1.0,
                                np.where(ages > cue["hi"], cue["late"], cue["early"]))
        self.CUE_NEXT = np.where(ages < cue["next_age"], cue["next"], cue["other"])

    # MARK: - the grid

    def _age_prior(self, k: int) -> np.ndarray:
        """Where in its course a stage is when nothing says when it began: P(age) ~ S(age)."""
        if k in (I_BEFORE, I_AFTER):
            out = np.zeros(AGES)
            out[0] = 1.0
            return out
        s = self.S[k].copy()
        return s / s.sum()

    def _pool(self, total: float, level: int = 0) -> np.ndarray:
        """`total` spread over the Zikr's stages by their usual length, each over its ages."""
        g = np.zeros((LEVELS, NS, AGES))
        weights = np.array([self.mean_len[k] if I_OPEN <= k <= I_SHAJRA else 0.0 for k in range(NS)])
        weights = weights / weights.sum()
        for k in range(I_OPEN, I_SHAJRA + 1):
            g[level, k] = total * weights[k] * self._age_prior(k)
        return g

    def start(self, t: float, known_stage: str | None = None, joined_late: bool = False,
              share: float | None = None) -> None:
        """Begin following at `t`: before the Zikr (with a share of the belief
        on "already under way, stage unknown"), joined late (mostly under way,
        unknown), or with the platform showing `known_stage`. `share`: the
        share "already under way" (default by the session type, or joined_late)."""
        p = dict(self.params["pool"])
        if share is not None:
            p["joined_late"] = p["daily"] = p["tahajjud"] = float(share)
        T = int(math.floor(t))
        g = np.zeros((LEVELS, NS, AGES))
        known = OPEN if known_stage in OPENING else (known_stage if known_stage in CALLED else None)
        self.shown_stage, self.shown_index, self.open_pos = None, I_BEFORE, -1
        self.heard_at, self.blocked, self.unknown_start, self.last_cue = {}, None, False, {}
        self.room_acc = 0.0
        self.named_upto = I_BEFORE
        # A start from the platform's stage (a relay restarted mid-Zikr) knows only what was posted
        # last - stale, or "latifa-1" for the return (15 Nov review: d11/d12 restarted in the return
        # never heard Ahadiyat's call, it was never asked about): every stage is asked about until a
        # stage is shown from what is heard.
        self.fresh_known = known_stage is not None
        if known is not None:
            # the platform's stage counts as heard; its "latifa-1" may be the return
            self.named_upto = I_RETURN if known == "latifa-1" else IDX[known]
        self.unanchored, self.joined = known is None, bool(joined_late)
        if known is not None:
            k = IDX[known]
            # The platform shows the return to the 1st Latifa as the 1st Latifa: a start with
            # "latifa-1" on the platform may be either (a relay restarted during the return; 15 Nov
            # review: seeded as the 1st Latifa alone, every Muraqaba call after it was taken for noise).
            # Both are believed, by their usual lengths, and both stay candidates for the next call.
            kinds = [k, I_RETURN] if known == "latifa-1" else [k]
            weights = np.array([self.mean_len[j] for j in kinds], dtype=float)
            weights = weights / weights.sum() if weights.sum() > 0 else np.full(len(kinds), 1.0 / len(kinds))
            for j, w in zip(kinds, weights):
                g[SHOWN_LEVEL, j] = p["known"] * w * self._age_prior(j)
                if j + 1 < NS:
                    # (or the stage after it, just begun, unconfirmed. Tried 15 Nov: the stage after it
                    # believed entered unheard (level 2) over 3 minutes - the platform one behind - gave
                    # 324/342 later calls after a restart against 315, but one wrong card, t13's 7th
                    # Latifa call read as the 6th's: kept at level 0)
                    g[0, j + 1, :30] += (1 - p["known"]) * 0.6 * w / 30
            g += self._pool((1 - p["known"]) * 0.4)
            self.shown_stage, self.shown_index = known_stage, k
        else:
            share = p["joined_late"] if joined_late else p["tahajjud" if self.tahajjud else "daily"]
            g[0, I_BEFORE, 0] = 1.0 - share
            g += self._pool(share)
            # Strict (theta_join) until a stage is shown or an opening event, a typed cue or the
            # platform anchors the session: a stage first shown without any of them is a join in disguise.
            self.unknown_start = True
        g /= g.sum()
        self.g0, self.t0 = g, T
        self.now = max(float(t), float(T))
        self.cur, self.cur_t, self.dirty = None, None, True
        self.events, self.bursts, self.silent = {}, {}, []
        self.started = True
        how = "joined late" if joined_late else (f"the platform showing {known_stage}" if known else "from the beginning")
        self._note(t, f"start, {how} ({'Tahajjud' if self.tahajjud else 'Daily'})")

    def _ensure(self, t: float) -> None:
        if not self.started:
            self.start(t)

    def _silent_kind(self, T: int) -> str | None:
        found = None
        for a, b, kind in self.silent:
            if a <= T < b:
                if kind == "loss":
                    return kind   # sound lost (or a span too short to be the room's own silence) wins
                found = kind
        return found

    def _second(self, g: np.ndarray, T: int) -> np.ndarray:
        """The grid at second T -> T+1, with the events of second T applied."""
        burst = None
        for ev in self.events.get(T, ()):
            if ev["kind"] == "burst":
                burst = ev
            elif ev["kind"] == "opening":
                g = self._apply_opening(g, ev)
            elif ev["kind"] == "room":
                g = self._apply_room(g, ev)
            else:
                g = self._apply_cue(g, ev)
        heard = None
        if burst is not None:
            rep, adv, sure, talk = self._burst_factors(burst)
            # A burst the evidence holds more likely not a call (P(call) under heard_min_pcall at
            # both of its checks) may still be the call - the belief moves - but never counts as a
            # call heard: the stage it would start is never shown on it, nor later by time alone
            # (a stray sound when a call is due, then the real call late, showed stages early).
            weak = max(float(burst.get("p_call", 1.0)), float(burst.get("p_call_max", 0.0))) \
                < float(self.params.get("heard_min_pcall", 0.0))
            stay = g * self.KEEP
            # not a call (x1; before/after the Zikr and in the opening: talk or a recitation that sounds
            # like a call, x talk), or the stage's call said again
            keep = stay * talk[None, :, None] + (stay * rep if weak else relevel(stay * rep, SAID_AGAIN))
            move = g * self.MOVE
            ended = (g * self.ADV).sum(axis=2) * adv[None, :]
            # An opening heard and confirmed (level 3) reports its own 1st Latifa (opening.py: its call's
            # words or its end); a burst inside the opening's voice is not that call (t10: a burst in the
            # Shahadah read as "pehla latifa" took the belief off the opening). Only an opening believed
            # but not heard (levels 0-2: a join, an unconfirmed first recitation) ends on a burst.
            ended[SHOWN_LEVEL, I_OPEN] = 0.0
            # The Zikr begun with its opening unheard (joined at the 1st Latifa, the opening not in
            # the feed): "before" goes straight to the 1st Latifa on a burst that is its call. From
            # "before" (level 0) that is never more than a first named call (level 1): a Bayan's
            # "pehla latifa" alone shows nothing.
            skip = (g[:, I_BEFORE].sum(axis=1) * float(self.params.get("opening_unheard_rate", 0.0))
                    * float(adv[I_OPEN]))
            # A call confirms a path not yet confirmed only if its words name that stage:
            # a call-like sound whose words say nothing confirms nothing (a Bayan's loud words).
            if weak:
                heard = relevel(ended, DOWN)
                skip = relevel(skip[:, None], DOWN)[:, 0]
            else:
                heard = relevel(ended * sure[None, :], UP) + relevel(ended * (1.0 - sure)[None, :], UNNAMED)
                skip = relevel(skip[:, None] * sure[I_OPEN], UP)[:, 0] + relevel(skip[:, None] * (1 - sure[I_OPEN]), UNNAMED)[:, 0]
        else:
            kind = self._silent_kind(T)
            if kind is None:
                keep, move = g * self.KEEP, g * self.MOVE
            else:
                k_keep, k_move = self.SILENT.get(kind, self.SILENT["zero"])
                keep, move = g * k_keep, g * k_move
        new = np.empty_like(g)
        new[:, :, 1:] = keep[:, :, :-1]
        new[:, :, 0] = 0.0
        new[:, :, -1] += keep[:, :, -1]
        out = move.sum(axis=2)                            # (LEVELS, NS): ended, the next call not heard
        # The opening's end not reported (no 1st Latifa event, no call heard) leaves the 1st Latifa
        # believed but not heard (level 2): it is never shown on time alone (15 Nov review: a false
        # opening in a Bayan showed the 1st Latifa 22 s after it on time alone; no recorded session
        # needed that path).
        silent = relevel(out, DOWN)
        silent[:, I_BEFORE] = out[:, I_BEFORE]
        silent[:, I_SHAJRA] = out[:, I_SHAJRA]            # (the Shajra ends the Zikr: there is no call)
        if I_L1 <= self.shown_index < I_SHAJRA:
            # The Zikr was followed to here and its Shajra never shown: a path on which the Shajra
            # has come and gone meanwhile is ruled out (it is recited aloud, half a minute and more).
            # 11 December: Masjid-e-Nabawi lasted 4 min 30 s, the belief drifted to "after the
            # Zikr", and the Shajra's own call, named 0.73-0.88, then showed nothing.
            silent[2:, I_SHAJRA] = 0.0
        new[:, 1:, 0] += silent[:, :-1]
        if heard is not None:
            new[:, 1:, 0] += heard[:, :-1]
            new[:, I_L1, 0] += skip
        total = new.sum()
        if not total > 0 or not np.isfinite(total):
            return g  # nothing explains it (cannot happen with the floors): keep the belief
        return new / total

    def _grid(self) -> np.ndarray:
        """The belief now (every event up to now applied)."""
        T = int(math.floor(self.now)) + 1
        if self.dirty or self.cur is None or self.cur_t is None or self.cur_t > T:
            g, t = self.g0, self.t0
        else:
            g, t = self.cur, self.cur_t
        while t < T:
            g = self._second(g, t)
            t += 1
        self.cur, self.cur_t, self.dirty = g, T, False
        return g

    def _advance_to(self, t: float) -> None:
        """Move the clock; fold the seconds older than HORIZON into g0."""
        self.now = max(self.now, float(t))
        target = int(math.floor(self.now)) - HORIZON
        if target > self.t0:
            g = self.g0
            for T in range(self.t0, target):
                g = self._second(g, T)
                self.events.pop(T, None)
            self.g0, self.t0 = g, target
            self.bursts = {k: v for k, v in self.bursts.items() if v[0] >= target}
            self.silent = [s for s in self.silent if s[1] >= target - 1]

    def _place(self, t: float) -> int:
        T = int(math.floor(t))
        if T < self.t0:
            self._note(self.now, f"evidence from {t:.1f} came after the open window: applied at {self.t0}")
            T = self.t0
        return T

    def _add(self, T: int, ev: dict) -> None:
        self.seq += 1
        ev = dict(ev, _seq=self.seq)
        self.events.setdefault(T, []).append(ev)
        self.events[T].sort(key=lambda e: (e.get("t", T), e["_seq"]))
        if self.cur_t is None or T < self.cur_t:
            self.dirty = True

    # MARK: - evidence

    def _identity(self, ev: dict) -> np.ndarray:
        """The identity factor of each stage's call: n x a softmax over the n
        distinct stages scored (1 = no information either way), floored;
        params["unscored"] for the stages not scored; 0 for before/opening/after."""
        idf = np.full(NS, float(self.params["unscored"]))
        idf[:I_L1] = 0.0
        idf[I_AFTER] = 0.0
        values = {}
        for stage, v in (ev.get("loglik") or {}).items():
            if v is None or not np.isfinite(v):
                continue
            stage = "latifa-1" if stage == RETURN else stage   # the same words
            if stage in IDX and I_L1 <= IDX[stage] <= I_SHAJRA:
                values[stage] = max(values.get(stage, -1e9), float(v))
        if not values:
            return idf
        top = max(values.values())
        weights = {s: math.exp(v - top) for s, v in values.items()}
        z = sum(weights.values())
        n = len(weights)
        floor, cap = float(self.params["identity_floor"]), float(self.params["identity_cap"])
        for stage, w in weights.items():
            idf[IDX[stage]] = min(cap, n * ((1 - floor) * w / z + floor / n))
            if stage == "latifa-1":
                idf[I_RETURN] = idf[IDX[stage]]
        return idf

    def _lr_call(self, ev: dict) -> float:
        lo, hi = self.params["p_call_clip"]
        p = min(max(float(ev.get("p_call", 0.0)), lo), hi)
        prior = min(max(float(ev.get("prior", self.params["evidence_prior"])), 1e-3), 1 - 1e-3)
        return (p / (1 - p)) / (prior / (1 - prior))

    def _burst_factors(self, ev: dict) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        """rep (NS, AGES): a repeat's weight over a non-call's; adv (NS,): the
        call of stage k+1 heard, over a non-call, per unit hazard of stage k;
        sure (NS,): 1 where the burst's words name stage k+1 (identity factor
        >= params["identity_names"]), else 0; talk (NS,): the weight of "not a
        call" - 1 in the Zikr, where a sound that seems a call and is not one is
        rare; before and after it and in the opening, where talk and recitation
        often sound like calls, (1 - b) + b x LR (b = params["talk_calllike"])."""
        if "_factors" not in ev:
            lr = self._lr_call(ev)
            idf = self._identity(ev)
            lam = self.params["noncall_rate"]
            rep = (self.RHO[None, :] / lam) * (lr * idf)[:, None]
            adv = np.zeros(NS)
            adv[:-1] = lr * idf[1:] / lam
            # The 1st Latifa's call is inside the opening's voice, and opening.py reports it; a burst
            # that names it counts too (15 Nov review: with the opening not heard - the relay joined
            # at the 1st Latifa, or the opening lost - no burst could ever enter the 1st Latifa, and
            # its call was taken for the return's).
            sure = np.zeros(NS)
            sure[:-1] = (idf[1:] >= float(self.params["identity_names"])).astype(float)
            b = float(self.params["talk_calllike"])
            talk = ev.get("talk")   # the share of the room's last talk readings that were talk (the picker's)
            if talk is not None:
                # call-like talk needs talk: a room that is silent or chanting rarely makes a burst
                # that sounds like a call and is not one
                quiet = float(self.params.get("talk_calllike_quiet", b))
                b = quiet + (b - quiet) * min(max(float(talk), 0.0), 1.0)
            talk = np.ones(NS)
            talk[[I_BEFORE, I_OPEN, I_AFTER]] = (1.0 - b) + b * lr
            ev["_factors"] = (rep, adv, sure, talk)
        return ev["_factors"]

    def _apply_opening(self, g: np.ndarray, ev: dict) -> np.ndarray:
        """An opening event as soft evidence: right with probability conf. An
        opening not yet confirmed (its first recitation alone: confirmed=False)
        is believed but not heard (level 0: a named call from it is a first
        call, never shown on its own); a retraction (retract=True: the
        recitation was not followed by the next one - a Bayan quoting the 3rd
        Kalimah) puts the opening's belief back on "before"."""
        c = min(max(float(ev.get("conf", 0.9)), 0.01), 0.999)
        g = g.copy()
        if ev.get("retract"):
            # the opening (and, retracted after its 1st Latifa, that 1st Latifa) back on "before"
            states = [I_OPEN, I_L1] if ev["stage"] == "latifa-1" else [I_OPEN]
            for k in states:
                g[0, I_BEFORE, 0] += float(g[:, k].sum())
                g[:, k] = 0.0
            total = g.sum()
            return g / total if total > 0 else g
        if ev.get("confirmed") is False and ev["stage"] in OPENING:
            before = (float(g[:, I_BEFORE].sum()) + float(g[:, I_AFTER].sum())
                      + float(g[:2, I_L1:I_AFTER].sum()))
            g[:, I_BEFORE] *= 1 - c
            g[:, I_AFTER] *= 1 - c
            g[:2, I_L1:I_AFTER] *= 1 - c
            g[0, I_OPEN, min(OPENING_OFFSET.get(ev["stage"], 0), AGES - 1)] += c * before
            total = g.sum()
            return g / total if total > 0 else g
        # "after" (a Zikr over, or a guess of one under way that ran out unheard) is no Zikr
        # under way either: a new opening starts from it as from "before" - and so does a
        # guess that the Zikr is under way that no named call ever confirmed (levels 0-1).
        if ev["stage"] == "latifa-1":
            before = (float(g[:, I_BEFORE].sum()) + float(g[:, I_AFTER].sum())
                      + float(g[:2, I_L1 + 1:I_AFTER].sum()))
            opening = float(g[:, I_OPEN].sum())
            g[:, I_BEFORE] *= 1 - c
            g[:, I_OPEN] *= 1 - c
            g[:, I_L1 + 1:] *= 1 - c
            spread = self.params["latifa1_spread"]
            g[SHOWN_LEVEL, I_L1, 0] += c * opening + c * before * spread["now"]
            n = int(min(spread["max_age"], AGES - 1))
            if n > 0:   # heard with no opening before it: it may have begun unheard
                g[SHOWN_LEVEL, I_L1, 1:n + 1] += c * before * (1 - spread["now"]) / n
            g[SHOWN_LEVEL, I_L1] += g[:SHOWN_LEVEL, I_L1].sum(axis=0)
            g[:SHOWN_LEVEL, I_L1] = 0.0
        else:
            before = (float(g[:, I_BEFORE].sum()) + float(g[:, I_AFTER].sum())
                      + float(g[:2, I_L1:I_AFTER].sum()))
            g[:, I_BEFORE] *= 1 - c
            g[:, I_L1:] *= 1 - c
            g[SHOWN_LEVEL, I_OPEN, min(OPENING_OFFSET.get(ev["stage"], 0), AGES - 1)] += c * before
            g[SHOWN_LEVEL, I_OPEN] += g[:SHOWN_LEVEL, I_OPEN].sum(axis=0)
            g[:SHOWN_LEVEL, I_OPEN] = 0.0
        total = g.sum()
        return g / total if total > 0 else g

    def _apply_room(self, g: np.ndarray, ev: dict) -> np.ndarray:
        """A talk reading of the room (sound present), as weighed when it came
        (room()): "not under way" (before / after) against the rest."""
        factor = float(ev.get("factor", 1.0))
        if factor == 1.0:
            return g
        g = g.copy()
        g[:, I_BEFORE] *= factor
        g[:, I_AFTER] *= factor
        total = g.sum()
        return g / total if total > 0 else g

    def _room_step(self, talk: bool) -> float:
        """The factor one talk reading puts on "not under way". Talk is what a
        Bayan is made of; the Lataif's chant reads as no talk (fit_room.py: P(talk)
        before the Zikr and in the Lataif, by session type). Consecutive readings
        of one sound are far from independent, so each is tempered (alpha) and
        their sum is held within +-bound (log): the room's talk is worth at most
        exp(bound) : 1 either way, however long it goes on."""
        room = self.params.get("room") or {}
        table = (room.get("p_talk") or {}).get("tahajjud" if self.tahajjud else "daily") or {}
        if "before" not in table or "lataif" not in table:
            return 1.0
        pb = min(max(float(table["before"]), 0.02), 0.98)
        pl = min(max(float(table["lataif"]), 0.02), 0.98)
        step = float(room.get("alpha", 0.3)) * (math.log(pb / pl) if talk else math.log((1 - pb) / (1 - pl)))
        bound = float(room.get("bound", 2.3))
        new = min(max(self.room_acc + step, -bound), bound)
        factor = math.exp(new - self.room_acc)
        self.room_acc = new
        return factor

    def _apply_cue(self, g: np.ndarray, ev: dict) -> np.ndarray:
        """A typed cue or a host's platform change naming a stage: it began within
        [t-150, t-2] s (or the host is late and the next stage just began; else
        the host is wrong)."""
        stage = ev["stage"]
        own = [I_OPEN] if stage in OPENING else ([I_L1, I_RETURN] if stage == "latifa-1" else
                                                 ([IDX[stage]] if stage in IDX else []))
        if not own:
            return g
        cue = self.params["typed"]
        like = np.full((NS, AGES), cue["other"])
        # A host's cue names a stage of a Zikr under way: never typed before it or after it.
        like[I_BEFORE] = like[I_AFTER] = cue.get("outside", cue["other"])
        for k in own:
            if k + 1 < NS:
                like[k + 1] = np.maximum(like[k + 1], self.CUE_NEXT)
        for k in own:
            like[k] = self.CUE_OWN
        g = g * like[None]
        for k in own:   # the path agrees with a host: confirmed, as heard
            ok = like[k] >= 1.0
            g[SHOWN_LEVEL, k, ok] += g[:SHOWN_LEVEL, k, ok].sum(axis=0)
            g[:SHOWN_LEVEL, k, ok] = 0.0
        total = g.sum()
        g = g / total if total > 0 else g
        # Hosts are late but rarely wrong: `trust` of the belief goes to the named stage,
        # begun in the cue's window, whatever the belief held before (a belief with no
        # mass on it - a Daily held "before the Zikr" - would otherwise ignore the host).
        trust = float(cue.get("trust", 0.0))
        if trust > 0:
            k = max(own, key=lambda j: float(g[:, j].sum())) if len(own) > 1 else own[0]
            window = like[k] >= 1.0
            shape = np.where(window, self.S[k], 0.0)
            if shape.sum() > 0:
                g = g * (1.0 - trust)
                g[SHOWN_LEVEL, k] += trust * shape / shape.sum()
        return g

    # MARK: - what the picker calls

    def opening(self, ev: dict) -> None:
        """An opening event (opening.py)."""
        t = float(ev["t"])
        self._ensure(t)
        if ev.get("stage") not in OPENING and ev.get("stage") != "latifa-1":
            return
        self._add(self._place(t), dict(ev, kind="opening"))
        self._advance_to(float(ev.get("at", t)))
        if ev.get("retract"):
            # the opening heard was not the Zikr's (never confirmed, or no Zikr followed its 1st
            # Latifa): nothing it showed stands, and the session is unanchored again
            if self.shown_index <= (I_L1 if ev["stage"] == "latifa-1" else I_OPEN):
                self.shown_stage, self.shown_index, self.open_pos = None, I_BEFORE, -1
                self.heard_at.pop("latifa-1", None)
            self.unknown_start = self.unanchored = True
            self._note(float(ev.get("at", t)), f"the opening from {t:.1f} retracted: {ev.get('why') or ''}")
            return
        if float(ev.get("conf", 0.0)) >= self.params["theta_open"] and ev.get("confirmed") is not False:
            self.unknown_start = self.unanchored = False   # the Zikr's own opening: the session is anchored
        self._decide_opening(ev)

    def burst(self, ev: dict) -> None:
        """A burst's evidence (evidence.py); a final one replaces the early one of the same id."""
        t = float(ev["t"])
        self._ensure(t)
        key = ev.get("id", ("t", round(t, 1)))
        old = self.bursts.get(key)
        stored = dict(ev, kind="burst")
        if old is not None:
            if old[1].get("early") is False and ev.get("early"):
                return   # the final evidence is in already
            try:
                self.events[old[0]].remove(old[1])
            except (KeyError, ValueError):
                pass
            T = old[0]
            # the burst sounded like a call at either check
            stored["p_call_max"] = max(float(old[1].get("p_call", 0.0)), float(old[1].get("p_call_max", 0.0)))
        else:
            T = self._place(t)
            while any(e["kind"] == "burst" for e in self.events.get(T, ())):
                T += 1   # one burst per second of the grid
        self.seq += 1
        stored["_seq"] = self.seq
        self.events.setdefault(T, []).append(stored)
        self.bursts[key] = (T, stored)
        self.dirty = True
        self._advance_to(float(ev.get("at", t)))
        self._decide("early" if ev.get("early") else "final", stored)
        # (after the decision: a call never vouches for the calls before itself)
        top = self._named_stage(ev)
        if top is not None:
            self.named_upto = max(self.named_upto, IDX[top])

    @staticmethod
    def _named_stage(ev: dict) -> str | None:
        """The stage a burst's words named (its identity, else a softmax of its loglik, at
        least 0.5), when it sounded like a call (P(call) at least 0.5); else None."""
        if float(ev.get("p_call", 0.0)) < 0.5:
            return None
        identity = dict(ev.get("identity") or {})
        if not identity:
            ll = {k: float(v) for k, v in (ev.get("loglik") or {}).items() if v is not None and np.isfinite(v)}
            if not ll:
                return None
            top = max(ll.values())
            z = sum(math.exp(v - top) for v in ll.values())
            identity = {k: math.exp(v - top) / z for k, v in ll.items()}
        if "latifa-1" in identity and RETURN in identity:   # the same words: counted as the earlier (vouches least)
            identity["latifa-1"] += identity.pop(RETURN)
        stage = max(identity, key=identity.get)
        return stage if identity[stage] >= 0.5 and stage in IDX else None

    def typed(self, t_seen: float, stage: str) -> None:
        """A host's typed cue for `stage`, seen at t_seen (the relay posts it itself)."""
        self._ensure(t_seen)
        if stage not in IDX and stage not in OPENING:
            return
        self.last_cue[stage] = float(t_seen)
        self.unknown_start = self.unanchored = False
        self._add(self._place(t_seen), dict(kind="cue", t=float(t_seen), stage=stage, source="typed"))
        self._advance_to(t_seen)
        self._note(t_seen, f"typed cue {stage}")

    def platform(self, t: float, stage: str | None) -> None:
        """The platform's stage changed (a host's tap or cue, or after a stage
        this decoder gave was refused): evidence, and where the decoder steps from."""
        self._ensure(t)
        if stage is None or (stage not in IDX and stage not in OPENING):
            return
        if stage == "latifa-1" and self.shown_index >= IDX["latifa-6"]:
            stage = RETURN   # the platform shows the return as the 1st Latifa
        same = self.shown_stage is not None and platform_id(stage) == platform_id(self.shown_stage)
        recent = max(self.last_cue.get(platform_id(stage), -1e9), self.last_cue.get(stage, -1e9))
        if not same and t - recent > 30.0:
            self._add(self._place(t), dict(kind="cue", t=float(t), stage=stage, source="platform"))
        self._advance_to(t)
        index = I_OPEN if stage in OPENING else IDX[stage]
        self.named_upto = max(self.named_upto, index)
        if index > self.shown_index or (index == I_OPEN and self.shown_index == I_OPEN):
            self.shown_stage, self.shown_index = stage, index
            if stage in OPENING:
                self.open_pos = max(self.open_pos, OPENING.index(stage))
        self.unknown_start = self.unanchored = False
        # A stage the relay refused stays refused until the platform is at it or past it (15 Nov
        # review: clearing it on every platform read offered the refused stage again each second).
        if self.blocked is not None and index >= self.blocked[0]:
            self.blocked = None
        if self.trace is not None:
            self.trace.append(dict(now=self.now, kind="platform", probs=self._probs(self._grid()).copy(),
                                   unanchored=self.unanchored, joined=self.joined, t=float(t), stage=stage))
        self._note(t, f"the platform shows {stage}")

    def silence(self, t0: float, t1: float, kind: str = "zero") -> None:
        """[t0, t1] had no sound: digital zero from the room ("zero") or sound
        the capture lost ("loss"). A call then may have gone unheard. Call it
        as a span grows (every few seconds) and again at its end: only the
        last HORIZON seconds can be revised, older ones count as heard."""
        self._ensure(t0)
        kind = kind if kind in self.params["silence_call"] else "zero"
        a, b = int(math.ceil(t0)), int(math.floor(t1))
        if b <= a:
            return
        for span in self.silent:
            if span[2] == kind and a <= span[1] and b >= span[0]:
                span[0], span[1] = min(span[0], a), max(span[1], b)
                break
        else:
            self.silent.append([a, b, kind])
        if self.cur_t is None or a < self.cur_t:
            self.dirty = True
        self._advance_to(t1)

    def room(self, t: float, talk: bool) -> None:
        """A talk reading of the room at t (the picker's, while nothing is shown):
        talk or the Zikr's own sound (no talk)."""
        self._ensure(t)
        factor = self._room_step(bool(talk))
        if factor != 1.0:
            self._add(self._place(t), dict(kind="room", t=float(t), talk=bool(talk), factor=factor))
        self._advance_to(t)

    def tick(self, t: float) -> None:
        """The clock moved on. Time alone can only settle what was heard: a call
        heard but not yet sure enough becomes sure as its rivals run out of time
        (theta_tick); and the 1st Latifa follows a heard opening by its usual length."""
        self._ensure(t)
        self._advance_to(t)
        self._decide("tick")

    # MARK: - what the decoder believes

    def _posterior(self, g: np.ndarray | None = None) -> np.ndarray:
        g = self._grid() if g is None else g
        return g.sum(axis=(0, 2))

    @staticmethod
    def _probs(g: np.ndarray) -> np.ndarray:
        """P(the stage now is s, level 3) for each stage s."""
        return g[SHOWN_LEVEL].sum(axis=1)

    def _map_age(self, g: np.ndarray, k: int) -> float:
        row = g[:, k].sum(axis=0)
        return float(np.argmax(row)) if row.sum() > 0 else 0.0

    def belief(self) -> list[tuple[str, float]]:
        """(stage, probability) from the most likely; "before" and "opening" are the decoder's own."""
        if not self.started:
            return [(BEFORE, 1.0)]
        post = self._posterior()
        order = np.argsort(-post)
        return [(STATES[k], round(float(post[k]), 4)) for k in order if post[k] >= 1e-4]

    def confirmed(self) -> float:
        """The share of the belief confirmed (two calls, or an event / a host agreeing)."""
        return float(self._grid()[2:].sum()) if self.started else 0.0

    def named(self, exclude=()) -> float:
        """The share of the belief on Zikr stages some heard call named (levels 1-3),
        leaving out the stages in `exclude`."""
        if not self.started:
            return 0.0
        g = self._grid()
        keep = [k for k in range(I_L1, I_AFTER) if STATES[k] not in exclude]
        return float(g[1:, keep].sum())

    def shown(self) -> str | None:
        return self.shown_stage

    def candidates(self, t: float | None = None) -> list[str]:
        """The stages worth scoring for a burst now: for the stages holding 99%
        of the belief, the stage itself (a repeat), the next and the one after
        (before the Zikr: the 1st to 3rd Latifa) - at most max_candidates of
        them, the likeliest calls first (a join's spread belief would ask for all)."""
        if not self.started:
            return ["latifa-1", "latifa-2", "latifa-3"]
        if t is not None:
            self._advance_to(t)
        post = self._posterior()
        chosen, total = [], 0.0
        for k in np.argsort(-post):
            chosen.append(int(k))
            total += post[k]
            if total >= 0.99:
                break
        weight: dict = {}
        for k in chosen:
            if k <= I_OPEN:
                steps = ((I_L1, 1.0), (I_L1 + 1, 0.3), (I_L1 + 2, 0.1))   # the opening not heard
            elif k < I_AFTER:
                steps = ((k, 0.3), (k + 1, 1.0), (k + 2, 0.3))            # said again / next / one missed
            else:
                steps = ()
            for j, w in steps:
                if I_L1 <= j <= I_SHAJRA:
                    weight[j] = weight.get(j, 0.0) + w * float(post[k])
        unsure = float(self._grid()[2:].sum()) < 0.5 or self.fresh_known
        most = int(self.params["max_candidates_unsure" if unsure else "max_candidates"])
        if unsure and most >= I_SHAJRA - I_L1:
            # Unsure (a join, a restart's first minutes): every stage, not only those the 99% of a
            # spread belief reaches - a burst's two checks ask the same stages (the picker), so a
            # stage left out of the early check would be left out of the final one too.
            return [STATES[k] for k in range(I_L1, I_SHAJRA + 1)]
        best = sorted(weight, key=lambda j: -weight[j])[:most]
        return [STATES[k] for k in sorted(best)] or ["shajra"]

    # MARK: - what is shown

    def _allowed(self, index: int) -> bool:
        if self.blocked is not None:
            stage_index, until = self.blocked
            if self.now >= until:
                self.blocked = None
            elif index <= stage_index:
                return False
        return True

    def _show(self, index: int, why: str) -> None:
        stage = STATES[index]
        answer = None
        try:
            answer = self.on_change(stage, why) if self.on_change else None
        except Exception as error:  # noqa: BLE001 - the relay's trouble is not the belief's
            self._note(self.now, f"on_change({stage}) failed: {error!r}")
        if answer is False:
            self.blocked = (index, self.now + self.params["refused_wait"])
            self._note(self.now, f"{stage} refused by the relay: following the platform")
            return
        self.shown_stage, self.shown_index = stage, index
        self.unknown_start = False
        self.fresh_known = False
        self._note(self.now, f"shown {stage}: {why}")

    def _theta(self, kind: str) -> float:
        theta = self.params[{"early": "theta_early", "tick": "theta_tick", "opening": "theta_open"}.get(kind, "theta")]
        if self.unknown_start:   # after a join; or a start nothing anchored yet (no opening heard: a Bayan?)
            theta = max(theta, self.params["theta_join" if self.joined else "theta_unanchored"])
        return theta

    def _decide(self, kind: str, ev: dict | None = None) -> None:
        g = self._grid()
        probs = self._probs(g)
        one = probs + g[1].sum(axis=1)       # one call heard since an unknown start counts too ...
        p_call = None if ev is None or ev.get("kind") != "burst" else float(ev.get("p_call", 0.0))
        if self.trace is not None and (kind != "tick" or one[I_L1:I_SHAJRA + 1].max() >= 0.5):
            self.trace.append(dict(now=self.now, kind=kind, probs=probs.copy(), one=one.copy(),
                                   unanchored=self.unanchored, joined=self.joined,
                                   t=None if ev is None else ev.get("t"), p_call=p_call))
        if p_call is not None and p_call < float(self.params["early_min_pcall" if kind == "early" else "final_min_pcall"]):
            return   # this burst alone does not sound enough like a call to show a stage on (time still may)
        s = decide(probs, self.shown_index, self._theta(kind))
        if s is None and self.unknown_start and self.joined:  # ... past theta_join1 only: one call, very clear
            s = decide(one, self.shown_index, max(self._theta(kind), self.params["theta_join1"]))
            if s is not None:
                probs = one
        if s is None or not self._allowed(s):
            return
        if not self._few_unheard(s, ev):
            return
        if ev is not None and ev.get("kind") == "burst":
            self.heard_at[STATES[s]] = float(ev["t"])
        self._show(s, self._why(s, probs, kind, ev, g))

    def _few_unheard(self, s: int, ev: dict | None) -> bool:
        """Whether showing stage s skips no more than max_unheard_show calls not
        heard since the stage shown (15 Nov review: a belief led astray showed
        the 7th Latifa on the 4th Latifa's call, '5 calls not heard'); more only
        on a call checked against every stage that named this one clearly."""
        if self.shown_index < I_L1:
            return True   # nothing of the Zikr shown yet (a join): two named calls decide
        # the calls between: not heard unless a heard call named a stage past the one shown
        skipped = s - max(self.shown_index, min(self.named_upto, s - 1)) - 1
        if skipped <= int(self.params.get("max_unheard_show", 99)):
            return True
        if ev is None or ev.get("kind") != "burst":
            return False
        cands = set(ev.get("candidates") or (ev.get("loglik") or {}).keys())
        identity = (ev.get("identity") or {}).get(STATES[s], 0.0)
        if s == I_RETURN:
            identity = max(identity, (ev.get("identity") or {}).get("latifa-1", 0.0))
        wide = len({("latifa-1" if c == RETURN else c) for c in cands}) >= len(CALLED) - 1
        return wide and identity >= float(self.params.get("identity_wide", 0.9))

    def _decide_opening(self, ev: dict) -> None:
        g = self._grid()
        probs = self._probs(g)
        if self.trace is not None:
            self.trace.append(dict(now=self.now, kind="opening", probs=probs.copy(), unanchored=self.unanchored,
                                   joined=self.joined, t=ev.get("t"), stage=ev.get("stage")))
        stage = ev["stage"]
        if stage in OPENING:
            pos = OPENING.index(stage)
            # The opening's first recitation is shown on the detector's own decision (`found`: its
            # text passed the fitted box), however tentatively it is believed; the others once the
            # belief holds the opening under way.
            sure = probs[I_OPEN] >= self.params["theta_open"] or bool(ev.get("found"))
            if self.shown_index <= I_OPEN and pos > self.open_pos and sure:
                self.open_pos = pos
                why = f"{describe(stage)} heard: {ev.get('why') or 'opening'} (conf {float(ev.get('conf', 0)):.2f})"
                answer = None
                try:
                    answer = self.on_change(stage, why) if self.on_change else None
                except Exception as error:  # noqa: BLE001
                    self._note(self.now, f"on_change({stage}) failed: {error!r}")
                if answer is not False:
                    self.shown_stage, self.shown_index = stage, I_OPEN
                    self._note(self.now, f"shown {stage}: {why}")
            return
        s = decide(probs, self.shown_index, self._theta("opening"))
        if s is not None and self._allowed(s):
            self.heard_at[STATES[s]] = float(ev["t"])
            self._show(s, f"{describe(STATES[s])}: {ev.get('why') or 'the opening ended'} "
                          f"(conf {float(ev.get('conf', 0)):.2f}, p={probs[s]:.2f})")

    def _why(self, s: int, probs: np.ndarray, kind: str, ev: dict | None, g: np.ndarray) -> str:
        stage = STATES[s]
        prev = self.shown_stage
        parts = []
        if ev is not None and ev.get("kind") == "burst":
            parts.append(f"call of {describe(stage)} @{float(ev['t']):.1f}: p={probs[s]:.2f}")
            since = self.heard_at.get(prev) if prev else None
            if since is not None:
                parts.append(f"{float(ev['t']) - since:.0f} s after {describe(prev)}")
            elif prev is not None:
                parts.append(f"after {describe(prev)}")
            if kind == "early":
                parts.append("early check")
            parts.append(f"P(call) {float(ev.get('p_call', 0)):.2f}")
        else:
            age = self._map_age(g, s)
            if s == I_L1 and self.shown_index == I_OPEN:
                parts.append(f"the opening's usual length has passed (the 1st Latifa about {age:.0f} s in): p={probs[s]:.2f}")
            else:
                parts.append(f"{describe(stage)}, about {age:.0f} s in: p={probs[s]:.2f} (its call heard, its rivals ruled out by time)")
        skipped = s - max(self.shown_index, min(self.named_upto, s - 1)) - 1
        if skipped > 0 and self.shown_index >= I_L1:
            parts.append(f"{skipped} call{'s' if skipped > 1 else ''} not heard")
        return ", ".join(parts)

    def _note(self, t: float, line: str) -> None:
        self.log.append((round(float(t), 1), line))
        if len(self.log) > 2000:
            del self.log[:1000]
