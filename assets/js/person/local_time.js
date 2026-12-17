// What a clock on somebody's wall says (docs/client.md, "A person's card"),
// by this browser's own zones (Intl), so daylight saving is always right:
// "3:42 pm local time", the day before it where it is another than the
// reader's, and how far ahead or behind where the clocks differ. Null for a
// zone this browser does not know. Pure: the smoke runs it in Node.
const PARTS = { year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", hourCycle: "h23" };
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MINUTE = 60_000;

// The clock there as if it were UTC's: two of them are as far apart as the
// clocks are.
const wall = (zone, now) => {
  const at = {};
  for (const { type, value } of new Intl.DateTimeFormat("en-US", { ...PARTS, timeZone: zone }).formatToParts(now)) at[type] = Number(value);
  return new Date(Date.UTC(at.year, at.month - 1, at.day, at.hour, at.minute));
};

const apart = (minutes) => {
  const far = Math.abs(minutes);
  const words = [far >= 60 && `${Math.floor(far / 60)} h`, far % 60 && `${far % 60} min`].filter(Boolean).join(" ");
  return words && ` (${words} ${minutes > 0 ? "ahead" : "behind"})`;
};

// `mine`: the reader's zone (the browser's own when not given).
export const localTime = (zone, now, mine) => {
  if (!zone) return null;
  try {
    const there = wall(zone, now);
    const here = wall(mine, now);
    const hour = there.getUTCHours();
    const clock = `${hour % 12 || 12}:${String(there.getUTCMinutes()).padStart(2, "0")} ${hour < 12 ? "am" : "pm"}`;
    const day = there.getUTCDate() === here.getUTCDate() ? "" : `${DAYS[there.getUTCDay()]} `;
    return `${day}${clock} local time${apart(Math.round((there - here) / MINUTE))}`;
  } catch (_) {
    return null;
  }
};

// Until the next minute begins.
export const untilNext = (now) => MINUTE - (now % MINUTE);
