// How long a page waits before it calls the server again, its socket gone
// (docs/client.md, "Who is online"). Pure: the smoke runs it in Node.
//
// One looked at: as Phoenix has it, at once and then every five seconds.
// One behind another tab calls too, so its reader stays online as long as
// they would have: in a second, then twice as long each time, ten seconds
// at most for about the first minute, so a drop of half that blinks nobody's
// dot; then half a minute at most, so it is back before a server just begun
// says who is away. After some eight minutes of that its reader is away
// anyway, and it calls every few minutes. Each wait is cut by up to half, by
// chance: the many hidden pages of a server that was away do not come back
// in one moment.
const LOOKED_AT = [10, 50, 100, 150, 200, 250, 500, 1000, 2000];

const most = (tries) => {
  if (tries <= 10) return Math.min(10_000, 1000 * 2 ** (tries - 1));
  return tries <= 30 ? 30_000 : 300_000;
};

export const reconnectAfter = (tries, hidden, chance) =>
  hidden ? Math.round(most(tries) * (1 - chance / 2)) : LOOKED_AT[tries - 1] || 5000;

// The browser says the network is back: all the pages that were on it know
// at once, so each waits a moment of its own.
export const backOnline = (chance) => Math.round(1000 * chance);
