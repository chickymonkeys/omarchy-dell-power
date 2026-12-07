const assert = require("node:assert/strict");
const M = require("./ControllerModel.js");
const defaults = M.defaults();
for (const k of ["automation", "saver", "brightness", "telemetry", "powerFlow"]) {
  assert.equal(defaults[k + "Enabled"], false);
  assert.equal(defaults[k + "Visible"], false);
}
assert.equal(defaults.chargingEnabled, true);
assert.equal(defaults.batteryDetailsVisible, false);
// Upstream's panel shows its history; it costs no helper and no process.
assert.equal(defaults.batteryHistoryEnabled, true);
assert.equal(defaults.batteryHistoryVisible, true);
const one = {
  id: "io.github.nipsen.dell-power",
  showPercentage: true,
  chargingVisible: false,
};
const two = { id: "io.github.nipsen.dell-power", showPercentage: false };
assert.equal(M.canonical({ layout: { left: [one], right: [two] } }, one.id).showPercentage, true);
assert.equal(M.canonical({ layout: {} }, one.id).chargeLimitStep, 5);
const status = {
  capabilities: { charging: true },
  wmi: { mode: "Custom" },
  thresholds: { start: 50, end: 80 },
  ppd: { profile: "balanced" },
  thermal: { profile: "quiet" },
};
assert.equal(
  M.permitted("charging", { chargingEnabled: true, chargingVisible: false }, status, true),
  true,
);
assert.equal(
  M.permitted("charging", { chargingEnabled: false, chargingVisible: true }, status, true),
  false,
);
assert.equal(M.permitted("charging", defaults, status, false), false);
assert.equal(M.sameCharge(status, { mode: "Custom", start: 50, end: 80 }), true);
assert.equal(M.sameCharge(status, { mode: "Standard", start: 50, end: 80 }), false);
assert.equal(M.sameProfile(status, { ppd: "balanced", dell: "quiet" }), true);
assert.equal(M.mappedProfile("cool"), "balanced");
assert.equal(M.mappedProfile("quiet"), "power-saver");
assert.equal(M.mappedProfile("performance"), "performance");
assert.equal(M.thermalFor("power-saver", ["balanced", "quiet"]), "quiet");
assert.equal(M.thermalFor("power-saver", ["balanced"]), null);
assert.equal(M.thermalFor("power-saver", ["low-power", "balanced", "performance"]), "low-power");
assert.equal(
  M.thermalFor("performance", ["balanced", "balanced-performance"]),
  "balanced-performance",
);
// Helper status sorts profiles; the Omarchy list does not. Both must render in one order.
assert.deepEqual(M.orderProfiles(["balanced", "performance", "power-saver"]), [
  "power-saver",
  "balanced",
  "performance",
]);
assert.deepEqual(M.orderProfiles(["power-saver", "balanced", "performance"]), [
  "power-saver",
  "balanced",
  "performance",
]);
assert.deepEqual(M.orderProfiles(["performance", "balanced"]), ["balanced", "performance"]);
assert.deepEqual(M.orderProfiles(["custom", "balanced"]), ["balanced", "custom"]);
assert.equal(M.sameList(["a", "b"], ["a", "b"]), true);
assert.equal(M.sameList(["a", "b"], ["b", "a"]), false);
assert.equal(M.sameList([], null), false);
function same(name, actual, expected) { assert.deepEqual(JSON.parse(JSON.stringify(actual)), JSON.parse(JSON.stringify(expected)), name) }
// ---- keeping the history while Omarchy's battery service is off ----
const HOUR = 1796479200, NOW = HOUR + 1200
const at = (seconds, plugged, screenOn, level) => ({ at: seconds, plugged, screenOn, level })
const first = M.recordUsage({}, null, at(HOUR - 60, true, true, 80), 90)
same("record: a first record keeps only the level", first[HOUR - 3600], { screen: 0, plugged: 0, used: 0, level: 80 })
const across = M.recordUsage(first, at(HOUR - 60, true, true, 80), at(HOUR + 30, false, true, 79.5), 90)
same("record: time splits at the hour", [across[HOUR - 3600].screen, across[HOUR - 3600].plugged, across[HOUR].screen, across[HOUR].plugged],
  [60, 60, 30, 30])
same("record: a drop counts as used in the hour it shows", [across[HOUR].used, across[HOUR].level], [0.5, 79.5])
const asleep = M.recordUsage({}, at(HOUR + 60, true, true, 70), at(HOUR + 960, true, true, 70), 90)
same("record: a suspend is screen-off, and plugged only if plugged at both ends", [asleep[HOUR].screen, asleep[HOUR].plugged], [0, 900])
const unplugged = M.recordUsage({}, at(HOUR + 60, true, true, 70), at(HOUR + 960, false, true, 60), 90)
same("record: a suspend that ends unplugged counts no plugged time", [unplugged[HOUR].plugged, unplugged[HOUR].used], [0, 10])
const screenOff = M.recordUsage({}, at(HOUR + 60, false, false, 70), at(HOUR + 90, false, true, 70), 90)
same("record: screen-off time is not screen-on time", screenOff[HOUR].screen, 0)
same("record: hours past the window are dropped",
  Object.keys(M.recordUsage({ [HOUR - 24 * 3600]: { screen: 1, plugged: 1, used: 1, level: 1 } }, null, at(NOW, false, true, 50), 90)),
  [String(HOUR)])

// The same steps through Omarchy's own copy, where it is installed.
const omarchyModel = "/usr/share/omarchy/shell/plugins/services/battery/BatteryModel.js"
if (require("fs").existsSync(omarchyModel)) {
  const Omarchy = require(omarchyModel)
  const steps = [at(HOUR - 7200, true, true, 90), at(HOUR - 7170, true, true, 90), at(HOUR - 3605, false, true, 88),
    at(HOUR - 3590, false, false, 87.5), at(HOUR - 1000, false, true, 81), at(HOUR + 40, true, true, 79), at(NOW, true, true, 84)]
  let ours = {}, theirs = {}, held = null
  for (const step of steps) {
    ours = M.recordUsage(ours, held, step, 90)
    theirs = Omarchy.recordUsage(theirs, held, step, 90)
    held = step
  }
  same("record: the same tally as Omarchy's battery service", ours, theirs)
}
console.log("Controller settings, guards, canonical state and ownership checks passed.");
