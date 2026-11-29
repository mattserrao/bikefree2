#!/usr/bin/env node
// The ride profile bikefree itself gives a graph map's preset (its first lap, every 10 m: [metre, ele, grade,
// lat, lon]), for the step-3 gate: bikefree2's route must match it (tests/test_ride_graph.gd).
//
//   node tools/dump_bikefree_profile.mjs <bikefree checkout> maps/source/cny.graph.json cny-howlett-hill \
//     > tests/fixtures/cny-howlett-hill.bikefree-profile.json
import { readFileSync } from 'node:fs';
const [bf, mapPath, presetId] = process.argv.slice(2);
const { graphNetwork } = await import(`${bf}/js/graph.js`);
const { loadNetwork, makePathRoute } = await import(`${bf}/js/network.js`);
const { routeAt } = await import(`${bf}/js/gpx.js`);
const json = JSON.parse(readFileSync(mapPath, 'utf8'));
const { base, network } = graphNetwork(json);
const net = loadNetwork(network, base);
const preset = net.presets.find((p) => p.id === presetId);
const route = makePathRoute(net, preset);
const ride = route.netRide;
const lap = route.lapM;
const rows = [];
for (let p = 0; p <= lap; p += 10) {
  const g = ride.grade ? ride.grade(p) : null;
  const at = routeAt(route, p);
  rows.push([p, +at.ele.toFixed(2), +at.grade.toFixed(3), +at.lat.toFixed(7), +at.lon.toFixed(7)]);
}
console.log(JSON.stringify({ map: json.id, preset: presetId, name: preset.name, lapM: lap, lapClimbM: route.lapClimbM, closes: !route.netOpen, rows }));
