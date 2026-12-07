// Shared settings/action helpers. No desktop or hardware side effects.
var featureDefaults = {
  charging: [true, true],
  thresholds: [true, true],
  thermal: [true, true],
  systemProfiles: [true, true],
  batteryDetails: [true, false],
  batteryHistory: [true, true],
  usb: [true, true],
  fanBoost: [true, true],
  telemetry: [false, false],
  powerFlow: [false, false],
  automation: [false, false],
  saver: [false, false],
  brightness: [false, false],
};
function defaults() {
  var out = {
    showPercentage: false,
    chargeLimitStep: 5,
    syncPpd: true,
    saverEnter: 20,
    saverExit: 25,
    brightnessCap: 30,
  };
  Object.keys(featureDefaults).forEach(function (k) {
    out[k + "Enabled"] = featureDefaults[k][0];
    out[k + "Visible"] = featureDefaults[k][1];
  });
  return out;
}
function canonical(barConfig, id) {
  var layout = barConfig && barConfig.layout ? barConfig.layout : {};
  var sections = ["left", "center", "right"];
  for (var i = 0; i < sections.length; i++) {
    var entries = layout[sections[i]] || [];
    for (var j = 0; j < entries.length; j++) {
      if (entries[j] && entries[j].id === id) return Object.assign(defaults(), entries[j]);
    }
  }
  return defaults();
}
function sameCharge(actual, applied) {
  return !!(
    actual &&
    applied &&
    actual.wmi &&
    actual.thresholds &&
    actual.wmi.mode === applied.mode &&
    actual.thresholds.start === applied.start &&
    actual.thresholds.end === applied.end
  );
}
function sameProfile(actual, applied) {
  if (
    !(
      actual &&
      applied &&
      actual.ppd &&
      actual.thermal &&
      actual.ppd.profile === applied.ppd &&
      actual.thermal.profile === applied.dell
    )
  )
    return false;
  if (applied.controllers)
    return JSON.stringify(profileState(actual).controllers) === JSON.stringify(applied.controllers);
  return true;
}
function charge(actual) {
  return {
    mode: actual.wmi.mode,
    start: actual.thresholds.start,
    end: actual.thresholds.end,
  };
}
function profile(actual) {
  return { ppd: actual.ppd.profile, dell: actual.thermal.profile };
}
function profileState(actual) {
  return {
    ppd: actual.ppd.profile,
    dell: actual.thermal.profile,
    controllers: actual.controllers.map(function (c) {
      return { name: c.name, profile: c.profile };
    }),
  };
}
function projectedProfile(actual, ppd, dell) {
  var s = profileState(actual);
  s.ppd = ppd;
  s.dell = dell;
  var cpu = ppd === "power-saver" ? "low-power" : ppd;
  s.controllers = s.controllers.map(function (c) {
    return {
      name: c.name,
      profile:
        c.name === actual.thermal.driver
          ? dell
          : ["SoC Power Slider", "intel_pstate", "amd_pstate"].indexOf(c.name) >= 0
            ? cpu
            : c.profile,
    };
  });
  return s;
}
function permitted(name, settings, status, compatible) {
  return (
    settings[name + "Enabled"] === true &&
    compatible === true &&
    status &&
    status.capabilities &&
    status.capabilities[name] === true
  );
}
function mappedProfile(dell) {
  return dell === "quiet" || dell === "low-power"
    ? "power-saver"
    : dell === "performance" || dell === "balanced-performance"
      ? "performance"
      : "balanced";
}
function thermalFor(ppd, choices) {
  var desired =
    ppd === "power-saver"
      ? ["quiet", "low-power"]
      : ppd === "performance"
        ? ["performance", "balanced-performance"]
        : ["balanced"];
  for (var i = 0; choices && i < desired.length; i++)
    if (choices.indexOf(desired[i]) >= 0) return desired[i];
  return null;
}
var PROFILE_ORDER = ["power-saver", "balanced", "performance"];
function orderProfiles(list) {
  var known = PROFILE_ORDER.filter(function (p) {
    return list.indexOf(p) >= 0;
  });
  return known.concat(
    list.filter(function (p) {
      return PROFILE_ORDER.indexOf(p) < 0;
    }),
  );
}
function sameList(a, b) {
  if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
  for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}
function validSnapshot(s) {
  return s && typeof s === "object" && s.before && s.applied;
}
// Battery history while Omarchy's battery service is off (Controller.qml):
// the service's own tally (shell/plugins/services/battery/BatteryModel.js,
// recordUsage), copied unchanged so a file kept here reads exactly as one the
// service kept. `held` is what has been true since the last record and `now`
// what is true at this one: { at, plugged, screenOn, level }, at in epoch
// seconds. Records further apart than maxGap span a suspend: the screen was
// off for it, and it was on external power only if it was at both ends.
function recordUsage(hours, held, now, maxGap) {
  var current = now.at - now.at % 3600
  var oldest = current - 23 * 3600
  var next = {}
  for (var key in hours) if (Number(key) >= oldest && Number(key) <= current) next[key] = hours[key]

  var slept = held && now.at - held.at > maxGap
  var plugged = held && held.plugged && (!slept || now.plugged)
  var screenOn = held && held.screenOn && !slept
  if (plugged || screenOn) {
    var end
    for (var t = Math.max(held.at, oldest); t < now.at; t = end) {
      var start = t - t % 3600
      end = Math.min(start + 3600, now.at)
      var hour = next[start] || { screen: 0, plugged: 0 }
      next[start] = {
        screen: hour.screen + (screenOn ? end - t : 0),
        plugged: hour.plugged + (plugged ? end - t : 0),
        used: hour.used,
        level: hour.level
      }
    }
  }

  var last = next[current] || { screen: 0, plugged: 0 }
  next[current] = {
    screen: last.screen,
    plugged: last.plugged,
    // A drop since a record older than the window is mostly older drain.
    used: (last.used || 0) + (held && held.at >= oldest ? Math.max(0, held.level - now.level) : 0),
    level: now.level
  }
  return next
}
if (typeof module !== "undefined")
  module.exports = {
    recordUsage: recordUsage,
    defaults: defaults,
    canonical: canonical,
    sameCharge: sameCharge,
    sameProfile: sameProfile,
    charge: charge,
    profile: profile,
    permitted: permitted,
    mappedProfile: mappedProfile,
    thermalFor: thermalFor,
    validSnapshot: validSnapshot,
    profileState: profileState,
    projectedProfile: projectedProfile,
    orderProfiles: orderProfiles,
    sameList: sameList,
  };
