import QtQuick
import Quickshell
import Quickshell.Io
import FixtureUPower
import "plugin" as Plugin

// What runs while every panel is closed, with source automation on (the poll
// ticks every 500 ms here, check_qml.py): nothing at all until a decision,
// which reads the status first, a failed read retried; an open panel polls
// the status, and Omarchy's readings only for a round without it.
ShellRoot {
  id: fixture
  property int stage: 0
  property int ticks: 0
  property int waited: 0
  property int mark: 0
  property int nextStage: 0
  property var passed: []
  property var failed: []
  readonly property var c: service.controller
  QtObject {
    id: shellApi
    property var barConfig: ({layout: {right: [{id: "io.github.nipsen.dell-power",
      automationEnabled: true, saverEnabled: false,
      acProfile: {ppd: "balanced", dell: "balanced"},
      batteryProfile: {ppd: "power-saver", dell: "cool"}}]}})
    function updateEntryInline(id, value) { barConfig = {layout: {right: [Object.assign({}, value, {id: id})]}}; return true }
  }
  Plugin.Service { id: service; shell: shellApi }
  readonly property string logPath: Qt.resolvedUrl("commands.jsonl").toString().replace(/^file:\/\//, "")
  FileView { id: log; path: fixture.logPath; blockAllReads: true; printErrors: false }
  Process {
    id: control
    clearEnvironment: true
    environment: ({PATH: "/usr/bin:/bin"})
    onExited: function(code) {
      if (code !== 0) { fixture.check(false, "fixture control"); fixture.finish() }
      else fixture.stage = fixture.nextStage
    }
  }
  // Every helper call so far: {operation, args}, oldest first.
  function calls() {
    log.path = ""
    log.path = logPath
    return log.text().split("\n").filter(function(line) { return line !== "" }).map(JSON.parse)
  }
  function since(n) { return calls().slice(n).map(function(x) { return x.operation }) }
  // Status reads after the mark, before the first profile write.
  function readsBeforeWrite(n) {
    var ops = since(n)
    return ops.slice(0, ops.indexOf("profile-owned-state")).filter(function(x) { return x === "status" }).length
  }
  function gate(option, value, next) {
    stage = -1; nextStage = next
    control.command = ["/usr/bin/python3", "-I", Qt.resolvedUrl("fixture-control.py").toString().replace(/^file:\/\//, ""), option]
      .concat(value !== "" ? [value] : [])
    control.running = true
  }
  // Settled: no action, the reads after it landed, and the status older
  // than a decision accepts (one and a half ticks).
  function quiet() { return !c.busy && ++waited > 12 }
  function check(value, label) {
    if (value) passed.push(label)
    else { failed.push(label); console.error("ASSERTION FAILED: " + label) }
  }
  function finish() {
    ticker.running = false
    console.log("FIXTURE_RESULT " + JSON.stringify({passed: passed, failed: failed, stage: stage}))
    Qt.quit()
  }
  Timer {
    id: ticker
    interval: 100; repeat: true; running: true
    onTriggered: {
      fixture.ticks++
      if (fixture.ticks > 300) { fixture.check(false, "closed fixture stalled at stage " + fixture.stage + " error=" + c.error); fixture.finish(); return }
      fixture.step()
    }
  }
  function step() {
    if (stage === 0) {
      // Startup applies the AC pair, then reads everything once.
      if (!(c.loaded && c.status && c.status.thermal.profile === "balanced")) return
      if (!quiet()) return
      mark = calls().length; waited = 0; stage = 1
    } else if (stage === 1) {
      if (++waited < 15) return
      check(since(mark).length === 0, "closed and idle, no helper or Omarchy program runs")
      gate("external-change", "", 2)
    } else if (stage === 2) {
      // Changed outside the plugin while closed, then unplugged.
      mark = calls().length; waited = 0
      UPower.displayDevice.state = UPowerDeviceState.Discharging
      UPower.onBattery = true
      stage = 3
    } else if (stage === 3) {
      if (c.busy || c.status.thermal.profile !== "cool") return
      var write = calls().filter(function(x) { return x.operation === "profile-owned-state" }).pop()
      check(c.error === "" && JSON.parse(write.args[3]).dell === "performance", "unplugging decides on the status read after it")
      check(readsBeforeWrite(mark) === 1, "one status read, then the battery pair")
      waited = 0; stage = 4
    } else if (stage === 4) {
      if (!quiet()) return
      gate("external-change", "", 5)
    } else if (stage === 5) {
      // A decision not prompted by the battery (settings, IPC) reads it too.
      c.configureSourceProfile("battery", "balanced", "quiet")
      stage = 6
    } else if (stage === 6) {
      if (c.busy || (c.status.thermal.profile !== "quiet" && c.error === "")) return
      check(c.error === "" && c.status.thermal.profile === "quiet", "a closed-panel setting change reads the status before writing")
      waited = 0; stage = 7
    } else if (stage === 7) {
      if (!quiet()) return
      gate("fail-status", "on", 8)
    } else if (stage === 8) {
      mark = calls().length
      UPower.onBattery = false
      stage = 9
    } else if (stage === 9) {
      if (c.busy || c.status === null || c.status.thermal.profile !== "balanced") return
      check(readsBeforeWrite(mark) === 2, "a failed read is retried until the AC pair applies")
      waited = 0; stage = 10
    } else if (stage === 10) {
      if (!quiet()) return
      mark = calls().length; waited = 0
      c.attachPanel("fixture", null)
      c.setPanelOpen("fixture", true)
      stage = 11
    } else if (stage === 11) {
      if (++waited < 15) return
      var open = since(mark)
      check(open.filter(function(x) { return x === "status" }).length >= 3 && open.indexOf("battery-info") < 0
        && open.indexOf("profile-list") < 0, "an open panel reads the status on every tick, which has the battery and profiles")
      gate("fail-status", "on", 15)
    } else if (stage === 15) {
      mark = calls().length; waited = 0; stage = 16
    } else if (stage === 16) {
      // A round with no status reads Omarchy's battery and profiles instead.
      var ops = since(mark)
      if ((ops.indexOf("battery-info") < 0 || ops.indexOf("profile-list") < 0 || c.status === null) && ++waited < 30) return
      check(ops.indexOf("battery-info") >= 0 && ops.indexOf("profile-list") >= 0, "without the status, Omarchy's readings stand in")
      mark = calls().length; waited = 0; stage = 17
    } else if (stage === 17) {
      if (++waited < 10) return
      var after = since(mark)
      check(after.indexOf("status") >= 0 && after.indexOf("battery-info") < 0 && after.indexOf("profile-list") < 0
        && c.batteryLoaded && Object.keys(c.batteryInfo).length === 0,
        "with the status back they stop, and their stale battery reading is dropped")
      gate("charge-mode", "none", 18)
    } else if (stage === 18) {
      mark = calls().length; waited = 0; stage = 19
    } else if (stage === 19) {
      // With no charge mode to count to, Omarchy's battery reading times the
      // charge to the kernel's limit, so it is read on every tick.
      if (++waited < 15) return
      check(since(mark).filter(function(x) { return x === "battery-info" }).length >= 2 && c.batteryInfo.time === "1h 5m"
        && since(mark).indexOf("profile-list") < 0, "without a charge mode Omarchy's battery reading is kept")
      gate("charge-mode", "Custom", 20)
    } else if (stage === 20) {
      c.setPanelOpen("fixture", false)
      waited = 0; stage = 12
    } else if (stage === 12) {
      if (++waited === 5) mark = calls().length
      if (waited < 20) return
      check(since(mark).length === 0, "closing it stops the reads")
      c.setFeature("automation", false, true)
      gate("fail-status", "on", 13)
    } else if (stage === 13) {
      // A closed read (after a resume or an action) fails, no policy on.
      mark = calls().length
      c.refresh()
      waited = 0; stage = 14
    } else if (stage === 14) {
      if (c.status === null && ++waited < 20) return
      check(c.status !== null && c.helperCompatible && since(mark).filter(function(x) { return x === "status" }).length === 2,
        "a failed read is retried with no policy on")
      finish()
    }
  }
}
