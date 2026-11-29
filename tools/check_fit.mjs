#!/usr/bin/env node
// Read a .fit file with Garmin's own FIT SDK and check it is a clean cycling activity — what
// Strava and Garmin Connect will see. Used on the file the end-to-end ride test writes:
//
//   (cd tools/fit && npm install)            # once
//   node tools/check_fit.mjs <file.fit> [expected.json]
//
// expected.json (from tests/test_ride_end_to_end.gd): {records, laps, timer_s, distance_m, avg_power}.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(new URL('./fit/package.json', import.meta.url));
const { Decoder, Stream } = await import(require.resolve('@garmin/fitsdk'));

const [file, expectedPath] = process.argv.slice(2);
if (!file) { console.error('usage: node tools/check_fit.mjs <file.fit> [expected.json]'); process.exit(2); }
const bytes = readFileSync(file);
const decoder = new Decoder(Stream.fromByteArray(Array.from(bytes)));
const fails = [];
const check = (ok, what) => { if (!ok) fails.push(what); };
check(decoder.isFIT(), 'is a FIT file');
check(decoder.checkIntegrity(), 'CRC integrity');
const { messages, errors } = decoder.read();
check(errors.length === 0, `decoder errors: ${errors.map(String).join('; ')}`);
const session = messages.sessionMesgs?.[0] ?? {};
const recs = messages.recordMesgs ?? [];
check(messages.fileIdMesgs?.[0]?.type === 'activity', 'file_id type is activity');
check(session.sport === 'cycling', `sport ${session.sport}`);
check(['indoorCycling', 'virtualActivity'].includes(session.subSport), `sub sport ${session.subSport}`);
check(messages.activityMesgs?.[0]?.numSessions === 1, 'one session');
for (let i = 1; i < recs.length; i++) if (recs[i].timestamp <= recs[i - 1].timestamp) { fails.push(`record ${i} out of order`); break; }
if (expectedPath) {
  const ex = JSON.parse(readFileSync(expectedPath, 'utf8'));
  check(recs.length === ex.records, `records ${recs.length} vs ${ex.records}`);
  check((messages.lapMesgs ?? []).length === ex.laps, `laps ${(messages.lapMesgs ?? []).length} vs ${ex.laps}`);
  check(Math.abs(session.totalTimerTime - ex.timer_s) < 1, `timer ${session.totalTimerTime} vs ${ex.timer_s}`);
  check(Math.abs(session.totalDistance - ex.distance_m) < 1, `distance ${session.totalDistance} vs ${ex.distance_m}`);
  check(session.avgPower === ex.avg_power, `avg power ${session.avgPower} vs ${ex.avg_power}`);
}
const km = (session.totalDistance / 1000).toFixed(2);
console.log(`${file}: ${recs.length} records, ${(messages.lapMesgs ?? []).length} laps, ${session.totalTimerTime} s, ${km} km, ` +
  `avg ${session.avgPower} W / ${session.avgCadence} rpm / ${session.avgHeartRate ?? '-'} bpm, ${session.sport}/${session.subSport}`);
if (fails.length) { console.error('FAIL\n  ' + fails.join('\n  ')); process.exit(1); }
console.log('OK: Garmin\'s FIT SDK reads it cleanly');
