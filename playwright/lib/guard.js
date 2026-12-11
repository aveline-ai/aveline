/**
 * A smoke runs only against a server of its own, on a fresh database of
 * its own. Every smoke requires this first (through ./browser), and it
 * stops the process before any page unless:
 *
 *   - PORT is set, is not 4780 (the owner's own server: never, whatever
 *     else is set), and is one of the smokes' ports, 4786-4789, unless
 *     AVELINE_SMOKE_PORT_OK=1 says another port is yours on purpose;
 *   - AVELINE_DEV_DATABASE (what the server on PORT was started with) is
 *     a lane database bin/smoke-dbs made fresh: a name ending in _l<N>,
 *     and never aveline_v2_dev or aveline_dev.
 *
 * bin/check --browser and --smokes set both. By hand:
 *
 *   bin/smoke-dbs aveline_<you>        # aveline_<you>_l1, fresh
 *   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 mix phx.server
 *   PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-signin/test.js
 *
 * The guard can only read what it is told: that the server on PORT really
 * serves that database is the caller's word (bin/check starts the server
 * with the same two variables).
 */
const OWNER_PORT = 4780;
const SMOKE_PORTS = [4786, 4787, 4788, 4789];
const OWNERS_DATABASES = ['aveline_v2_dev', 'aveline_dev'];

/** Why this environment may not run a smoke, or null when it may. */
function refusal(env) {
  const why = [];
  const raw = env.PORT;
  const port = Number(raw);
  if (raw === undefined || raw === '') {
    why.push(`PORT is unset, which means ${OWNER_PORT}, the owner's own server`);
  } else if (!/^[0-9]+$/.test(raw)) {
    why.push(`PORT is not a port: ${raw}`);
  } else if (port === OWNER_PORT) {
    why.push(`PORT is ${OWNER_PORT}, the owner's own server`);
  } else if (!SMOKE_PORTS.includes(port) && env.AVELINE_SMOKE_PORT_OK !== '1') {
    why.push(`PORT ${port} is outside the smokes' ports (4786-4789); AVELINE_SMOKE_PORT_OK=1 if it is yours on purpose`);
  }

  const db = env.AVELINE_DEV_DATABASE;
  if (!db) {
    why.push("AVELINE_DEV_DATABASE is unset, which means aveline_v2_dev, the owner's own");
  } else if (OWNERS_DATABASES.includes(db)) {
    why.push(`AVELINE_DEV_DATABASE is ${db}, the owner's own`);
  } else if (!/_l[0-9]+$/.test(db)) {
    why.push(`AVELINE_DEV_DATABASE is ${db}, not a fresh lane database (bin/smoke-dbs makes <base>_l1)`);
  }
  return why.length ? why.join('; and ') : null;
}

function guard() {
  const why = refusal(process.env);
  if (!why) return;
  console.error(
    `refusing to run a smoke: ${why}.\n` +
      'Run it through bin/check --browser (or --smokes), or by hand on a server of yours:\n' +
      '  bin/smoke-dbs aveline_<you>\n' +
      '  PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 mix phx.server\n' +
      '  PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/<smoke>/test.js'
  );
  process.exit(1);
}

// Loaded as a library by its own test (AVELINE_GUARD_TEST=1), it only
// exports; loaded by a smoke, it guards.
if (process.env.AVELINE_GUARD_TEST !== '1') guard();

module.exports = { refusal };
