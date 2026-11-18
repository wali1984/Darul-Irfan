// A Halqah's next Zikr from its Zikr times (the platform's group_zikr_sessions:
// weekdays 1 = Sunday, a clock time in the Halqah's own time zone). A time
// anchored to a prayer moves each day and is not counted down.

const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

/** The zone's wall clock at instant t: its date, weekday (1 = Sunday) and offset from UTC in minutes. */
function wall(t, zone) {
  const parts = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "2-digit",
    day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" }).formatToParts(t).map(p => [p.type, p.value]));
  const asUTC = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour % 24, +parts.minute, +parts.second);
  return { year: +parts.year, month: +parts.month - 1, day: +parts.day, offset: Math.round((asUTC - Math.floor(t.getTime() / 1000) * 1000) / 60000) };
}

/** The instant the zone's clock reads y-m-d h:mi (twice round, for the hours a clock change moves). */
function zoned(y, m, d, h, mi, zone) {
  const guess = Date.UTC(y, m, d, h, mi);
  let t = guess - wall(new Date(guess), zone).offset * 60000;
  t = guess - wall(new Date(t), zone).offset * 60000;
  return new Date(t);
}

function validZone(zone) {
  try { new Intl.DateTimeFormat("en-US", { timeZone: zone }); return true; } catch { return false; }
}

/** "Every day at 7:00 PM PST", "Every Monday and Thursday at 9:30 PM EST". */
export function zikrLabel(time, start) {
  const days = [...new Set(time.weekdays)].filter(d => d >= 1 && d <= 7).sort();
  const when = days.length === 7 ? "Every day" : "Every " + (days.length > 1
    ? days.slice(0, -1).map(d => DAYS[d - 1]).join(", ") + " and " + DAYS[days.at(-1) - 1] : DAYS[days[0] - 1]);
  const clock = new Intl.DateTimeFormat("en-US", { timeZone: time.timeZone, hour: "numeric", minute: "2-digit", timeZoneName: "short" }).format(start);
  return `${when} at ${clock}`;
}

/** The Zikr now on or next to come: {startsAt, endsAt, title, label}, or null. */
export function nextZikr(times, now = new Date()) {
  let best = null;
  for (const time of Array.isArray(times) ? times : []) {
    if (time.anchor || !Array.isArray(time.weekdays) || !time.weekdays.length || !validZone(time.timeZone)) continue;
    const today = wall(now, time.timeZone);
    // From yesterday (a Zikr begun before midnight may still be on) to a week ahead.
    for (let k = -1; k <= 7; k++) {
      const date = new Date(Date.UTC(today.year, today.month, today.day + k));
      if (!time.weekdays.includes(date.getUTCDay() + 1)) continue;
      const start = zoned(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate(), time.hour, time.minute, time.timeZone);
      const end = new Date(start.getTime() + Math.max(1, time.durationMinutes || 30) * 60000);
      if (end <= now) continue;
      if (!best || start < best.start) best = { start, end, time };
      break;
    }
  }
  return best && { startsAt: best.start.toISOString(), endsAt: best.end.toISOString(), title: best.time.title, label: zikrLabel(best.time, best.start) };
}

/** Every Zikr time as a line ("Every day at 7:00 PM PST"), soonest first, each once. */
export function schedule(times, now = new Date()) {
  const lines = (Array.isArray(times) ? times : []).map(t => nextZikr([t], now)).filter(Boolean)
    .sort((a, b) => Date.parse(a.startsAt) - Date.parse(b.startsAt)).map(n => n.label);
  return [...new Set(lines)];
}
