import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import FixtureUPower
import "plugin" as Plugin

// Battery history kept by the Controller while Omarchy's battery service is
// turned off (shell.json disabledPlugins, written by check_qml.py with a
// seeded usage.json): it takes the service's IPC target, saves the service's
// tally to the service's file, and gives both back once the service is on.
ShellRoot {
  id: fixture
  property int stage: 0
  property int ticks: 0
  property int waited: 0
  property var passed: []
  property var failed: []
  readonly property var c: service.controller
  readonly property int hour: Math.floor(Date.now() / 1000) - Math.floor(Date.now() / 1000) % 3600
  readonly property string usagePath: Quickshell.env("XDG_STATE_HOME") + "/omarchy/battery/usage.json"
  readonly property string configPath: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
  readonly property string sentinel: "{\"sentinel\":true}\n"

  QtObject {
    id: shellApi
    property var barConfig: ({layout: {left: [], center: [], right: [{id: "io.github.nipsen.dell-power"}]}})
    function serviceFor(id) { return id === "io.github.nipsen.dell-power" ? service : null }
    function updateEntryInline(id, settings) { return true }
  }
  Plugin.Service { id: service; shell: shellApi }
  FileView { id: reader; blockAllReads: true; printErrors: false }
  FileView { id: writer; atomicWrites: true; printErrors: false }

  // A fresh read: a new path makes the next text() wait for the load.
  function readUsage() {
    reader.path = ""
    reader.path = usagePath
    try { return JSON.parse(reader.text()) } catch (e) { return null }
  }
  function check(value, label) {
    if (value) passed.push(label)
    else { failed.push(label); console.error("ASSERTION FAILED: " + label) }
  }
  function finish() {
    console.log("FIXTURE_RESULT " + JSON.stringify({passed: passed, failed: failed, stage: stage}))
    ticker.running = false
    Qt.quit()
  }
  Timer {
    id: ticker
    interval: 100; repeat: true; running: true
    onTriggered: {
      fixture.ticks++
      if (fixture.ticks > 150) { fixture.check(false, "history fixture stalled at stage " + fixture.stage); fixture.finish(); return }
      fixture.step()
    }
  }
  function step() {
    if (stage === 0) {
      if (!c.recordingHistory || c.usageHeld === null) return
      check(Commons.IpcRegistry.handlerFor("battery") !== null, "takes the battery IPC target while Omarchy's service is off")
      check(!!c.usageTally[String(hour - 7200)] && c.usageTally[String(hour - 7200)].level === 91,
        "carries on from the hours the service saved")
      check(c.usageTally[String(hour)].level === 67, "tallies the current hour at the battery's level")
      var report = Commons.IpcRegistry.call("battery", "screen", ["off"])
      check(report.ran === true && c.screenOn === false && c.usageHeld.screenOn === false,
        "answers omarchy-brightness-display's screen-off report and records it")
      stage = 1
    } else if (stage === 1) {
      var saved = readUsage()
      if (!saved || !saved[String(hour)]) { if (++waited < 20) return }
      check(!!saved && !!saved[String(hour)] && saved[String(hour)].level === 67, "a screen change saves the current hour")
      check(!!saved && !!saved[String(hour - 7200)] && saved[String(hour - 7200)].screen === 1800,
        "the save keeps the service's earlier hours")
      // A record that is not saved: the file still says 67.
      UPower.displayDevice.percentage = 0.66
      c.attachPanel("fixture", null)
      c.setPanelOpen("fixture", true)
      waited = 0
      stage = 10
    } else if (stage === 10) {
      // Long enough for the file the panel opened to load, had it been read.
      if (++waited < 6) return
      check(c.usageHistory !== null && c.usageHistory.hours[hour].level === 66, "an open panel is shown the tally, not the older file")
      c.setPanelOpen("fixture", false)
      // Turning the service back on hands the file and the target back.
      writer.path = configPath
      writer.setText(JSON.stringify({version: 1, bar: {layout: {right: [{id: "io.github.nipsen.dell-power"}]}},
        disabledPlugins: ["omarchy.polkit"]}) + "\n")
      waited = 0
      stage = 2
    } else if (stage === 2) {
      if (c.recordingHistory) return
      check(Commons.IpcRegistry.handlerFor("battery") === null, "gives the battery IPC target back to the service")
      check(c.usageHeld === null && Object.keys(c.usageTally).length === 0, "forgets its tally once the service is on")
      check(Commons.IpcRegistry.call("battery", "screen", ["on"]).ran === false, "no longer answers screen reports")
      writer.path = usagePath
      writer.setText(sentinel)
      UPower.onBattery = true
      UPower.displayDevice.percentage = 0.6
      stage = 3
    } else if (stage === 3) {
      if (++waited < 10) return
      reader.path = ""
      reader.path = usagePath
      check(reader.text() === sentinel, "leaves the file to the service once it is on")
      finish()
    }
  }
}
