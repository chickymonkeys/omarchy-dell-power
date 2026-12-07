import QtQuick
import Quickshell
import QtTest
import qs.Ui as Ui
import FixtureUPower
import "plugin" as Plugin

ShellRoot {
  id: fixture
  property int stage: 0
  property int ticks: 0
  property var passed: []
  property var failed: []
  property var thresholdRequests: []
  QtObject {
    id: shellApi
    property var barConfig: ({layout: {right: [{id: "io.github.nipsen.dell-power"}]}})
    function serviceFor(id) { return service }
    function updateEntryInline(id, settings) {
      barConfig = {layout: {right: [Object.assign({}, settings, {id: id})]}}
      return true
    }
  }
  Ui.PluginBarApi {
    id: barApi
    pluginId: "io.github.nipsen.dell-power"
    moduleName: pluginId
    shell: shellApi
    foreground: "#e0e2ea"
    background: "#171b22"
    fontFamily: "CaskaydiaMono Nerd Font"
    barSize: 32
  }
  Plugin.Service { id: service; shell: shellApi }
  Window {
    id: window
    visible: true
    width: 440; height: 820
    color: "#171b22"
    Rectangle { anchors.fill: parent; color: "#171b22" }
    Plugin.Panel { id: panel; bar: barApi; settings: shellApi.barConfig.layout.right[0]; x: 20; y: 20 }
  }
  TestCase { id: input; when: false }
  function check(value, label) {
    if (value) passed.push(label)
    else { failed.push(label); console.error("ASSERTION FAILED: " + label) }
  }
  function find(item, name) {
    if (item.objectName === name) return item
    var children = item.children || []
    for (var i = 0; i < children.length; i++) { var match = find(children[i], name); if (match) return match }
    return null
  }
  function capture(name) {
    window.contentItem.grabToImage(function(result) { result.saveToFile(Qt.resolvedUrl(name).toString().replace(/^file:\/\//, "")) })
  }
  function finish() {
    console.log("FIXTURE_TICKS " + ticks)
    console.log("FIXTURE_RESULT " + JSON.stringify({passed: passed, failed: failed, stage: stage}))
    ticker.running = false
    Qt.quit()
  }
  property int settle: 0
  property var profileButton: null
  property var savedStatus: null
  property real flowHeight: 0
  property real chargeTop: 0
  Timer {
    id: ticker
    interval: 150
    running: true
    repeat: true
    onTriggered: {
      var c = service.controller
      fixture.ticks++
      if (fixture.ticks > 200) { fixture.check(false, "bounded UI fixture stage " + fixture.stage); fixture.finish(); return }
      // Let fades and the first status/profile-list round settle before looking.
      if (fixture.settle > 0) { fixture.settle--; return }
      var scroll = fixture.find(panel, "panelScroll")
      if (fixture.stage === 0 && c.loaded && c.helperCompatible) {
        // Read hours ago, before the panel closed: the hero shows UPower's.
        c.batteryInfo = Object.assign({}, c.batteryInfo, {percentage: "12%"})
        panel.open()
        fixture.check(fixture.find(panel, "heroPercent").text === "67%", "an opening panel shows the battery level now")
        fixture.settle = 4
        fixture.stage = 1
      } else if (fixture.stage === 1) {
        fixture.check(scroll && scroll.contentHeight <= scroll.height, "default everyday controls fit without scrolling")
        fixture.check(!fixture.find(panel, "thermalSection").expanded, "thermal controls collapsed by default")
        fixture.check(JSON.stringify(c.profiles) === JSON.stringify(["power-saver", "balanced", "performance"]),
          "sorted helper and Omarchy profile lists render in one canonical order")
        fixture.profileButton = fixture.find(panel, "profile-balanced")
        var saver = fixture.find(panel, "profile-power-saver"), perf = fixture.find(panel, "profile-performance")
        fixture.check(saver && perf && saver.x < fixture.profileButton.x && fixture.profileButton.x < perf.x, "profile buttons keep canonical positions")
        c.updateStatus(JSON.stringify(c.status))
        fixture.check(fixture.find(panel, "profile-balanced") === fixture.profileButton, "status republish keeps profile delegates")
        var marker = fixture.find(panel, "thresholdMouse")
        input.mouseMove(marker, -100, -100)
        fixture.capture("main.png")
        fixture.settle = 3
        fixture.stage = 17
      } else if (fixture.stage === 17) {
        // Omarchy's 24-hour history, read from the fixture's usage.json.
        // A look back, so it is a summary row under the controls: its line
        // carries the day's totals and the chart opens on demand.
        var history = fixture.find(panel, "historySection")
        var yOf = function(item) { return item.mapToItem(null, 0, 0).y }
        fixture.check(history && history.visible && panel.historyReady && !history.expanded
          && yOf(fixture.find(panel, "chargeSection")) < yOf(history) && !fixture.find(panel, "historyChart").visible,
          "battery history is a closed summary row below the controls")
        var columns = panel.usage.columns
        fixture.check(columns.length === 24 && columns[23].measured && columns[23].level === 67,
          "a recording current hour shows the battery level now")
        fixture.check(columns[0].level === -1 && !columns[9].measured && columns[9].level > 71 && columns[9].level < 79,
          "hours before the first reading stay empty and hours asleep sit on the line")
        fixture.check(history.summary === "9h 30m screen on · 69% used",
          "screen-on time and battery used add up the recorded hours, on the row's line")
        fixture.find(panel, "historySectionHeader").clicked()
        fixture.settle = 2
        fixture.stage = 170
      } else if (fixture.stage === 170) {
        fixture.check(fixture.find(panel, "historySection").expanded && fixture.find(panel, "historyChart").visible,
          "clicking the row opens the chart")
        var chart = fixture.find(panel, "historyMouse")
        input.mouseMove(chart, (5 + 0.5) * chart.width / 24, chart.height / 2)
        fixture.settle = 1
        fixture.stage = 18
      } else if (fixture.stage === 18) {
        var tip = fixture.find(panel, "historyTip")
        fixture.check(tip.visible && /^\d\d:\d\d – \d\d:\d\d used 8%$/.test(tip.text),
          "hovering an hour names its time and the battery it used")
        fixture.capture("main-history.png")
        fixture.settle = 3
        fixture.stage = 19
      } else if (fixture.stage === 19) {
        input.mouseMove(fixture.find(panel, "historyMouse"), -100, -100)
        fixture.check(!fixture.find(panel, "historyTip").visible, "the hour tooltip leaves with the pointer")
        fixture.find(panel, "historySectionHeader").clicked()
        var bar = fixture.find(panel, "thresholdMouse")
        fixture.check(!fixture.find(panel, "stopTick").visible, "outside Custom the bar shows no charge limit")
        input.mouseMove(bar, bar.width * 0.3, bar.height / 2)
        fixture.settle = 2
        fixture.stage = 20
      } else if (fixture.stage === 20) {
        fixture.check(fixture.find(panel, "stopTick").visible, "pointing at the bar previews the Custom limit")
        fixture.capture("main-limit-preview.png")
        fixture.settle = 2
        fixture.stage = 9
      } else if (fixture.stage === 9) {
        var marker = fixture.find(panel, "thresholdMouse")
        input.mouseClick(marker, marker.width * c.status.thresholds.end / 100, marker.height / 2)
        fixture.stage = 10
      } else if (fixture.stage === 10 && !c.busy && c.status.wmi.mode === "Custom") {
        fixture.check(c.status.thresholds.start === 50 && c.status.thresholds.end === 80,
          "unchanged inactive stop marker activates Custom thresholds")
        var marker = fixture.find(panel, "thresholdMouse")
        input.mousePress(marker, marker.width * c.status.thresholds.start / 100, marker.height / 2)
        input.mouseMove(marker, marker.width * 0.6, marker.height / 2 + 16, 50)
        fixture.check(panel.draggingStart && marker.preventStealing, "threshold drag retains pointer against panel scrolling")
        input.mouseRelease(marker, marker.width * 0.6, marker.height / 2 + 16)
        fixture.check(panel.previewStart === -1, "threshold release clears preview")
        fixture.stage = 11
      } else if (fixture.stage === 11 && !c.busy && c.status.thresholds.start === 60) {
        fixture.check(true, "threshold release submits snapped value through controller and helper")
        fixture.capture("main-custom.png")
        fixture.stage = 110
      } else if (fixture.stage === 110) {
        var perf = fixture.find(panel, "profile-performance")
        input.mouseClick(perf, perf.width / 2, perf.height / 2)
        fixture.check(panel.shownProfile === "performance", "clicked profile shows selected while applying")
        input.mouseClick(perf, perf.width / 2, perf.height / 2)
        fixture.check(c.queue.length === 0, "repeated click does not queue a duplicate action")
        fixture.stage = 12
      } else if (fixture.stage === 12 && !c.busy && c.activeProfile === "performance") {
        fixture.check(panel.pendingProfile === "", "verified profile settles the pending choice")
        var protect = fixture.find(panel, "charge-PrimAcUse")
        input.mouseClick(protect, protect.width / 2, protect.height / 2)
        fixture.stage = 13
      } else if (fixture.stage === 13 && !c.busy && c.status.wmi.mode === "PrimAcUse") {
        fixture.check(!!c.protectionSnapshot && c.protectionSnapshot.before.mode === "Custom", "Primarily AC chip captures protection Restore")
        fixture.settle = 2
        fixture.stage = 14
      } else if (fixture.stage === 14) {
        fixture.find(panel, "thermalSectionHeader").clicked()
        fixture.settle = 2
        fixture.stage = 15
      } else if (fixture.stage === 15) {
        fixture.check(fixture.find(panel, "restoreProtection").visible, "charging Restore appears beside the charge modes")
        fixture.capture("main-expanded.png")
        fixture.settle = 3
        fixture.stage = 16
      } else if (fixture.stage === 16) {
        fixture.check(["Threshold", "On battery", "Fully charged", "Charging"].indexOf(panel.modeLabel()) >= 0
          && (panel.heroStatusText === "Fully charged" || panel.heroStatusText === panel.modeLabel()
            || panel.activePhrases.indexOf(panel.heroStatusText) >= 0),
          "hero status keeps the upstream wording")
        var capacityStat = fixture.find(panel, "capacityStat")
        fixture.check(capacityStat.label === "Current capacity" && capacityStat.value === "34.3 Wh",
          "top stats show the energy stored now")
        // The helper's status has the battery, so Omarchy's reading is not taken.
        fixture.check(capacityStat.visible && Object.keys(c.batteryInfo).length === 0,
          "the stats show on the helper's battery reading alone")
        var details = fixture.find(panel, "detailsSection")
        fixture.check(JSON.stringify([capacityStat.value, details.summary]).indexOf("\u2248") < 0,
          "readings carry no estimate mark")
        // A pause under a non-Custom mode names that mode as the limit, and
        // reads Paused rather than Holding.
        var savedStatus = c.dellStatus
        var previousState = UPower.displayDevice.state
        c.dellStatus = Object.assign({}, c.dellStatus, {mode: "Adaptive"})
        UPower.displayDevice.state = UPowerDeviceState.PendingCharge
        var limitStat = fixture.find(panel, "limitStat")
        fixture.check(panel.chargingPaused && !panel.chargeThresholdActive
          && limitStat.label === "Charge limit" && limitStat.value === "Adaptive",
          "a pause in another mode names that mode as the charge limit")
        // Charging counts to the stop threshold only in Custom mode; the other
        // modes charge to 100% whatever threshold the kernel still reports.
        // 34.3 of 51.2 Wh at 15 W: 27m to 80%, 1h 8m to 100%, 2h 17m to empty.
        UPower.displayDevice.state = UPowerDeviceState.Charging
        c.dellStatus = Object.assign({}, c.dellStatus, {mode: "Custom", hasThresholds: true, start: 50, end: 80})
        fixture.check(limitStat.label === "Time to limit" && limitStat.value === "27m",
          "Custom mode counts to the stop threshold")
        c.dellStatus = Object.assign({}, c.dellStatus, {mode: "Adaptive"})
        fixture.check(limitStat.label === "Time to full" && limitStat.value === "1h 8m",
          "other modes count to 100% past a stale threshold")
        c.dellStatus = Object.assign({}, c.dellStatus, {mode: "PrimAcUse"})
        fixture.check(limitStat.label === "Time to full" && limitStat.value === "—",
          "an unreported ceiling has no time to count")
        UPower.displayDevice.state = UPowerDeviceState.Discharging
        fixture.check(limitStat.label === "Time left" && limitStat.value === "2h 17m",
          "a battery draining on AC shows the time left")
        // UPower's rate lags an unplug; the helper's reading of the battery (15 W) counts.
        var upowerRate = UPower.displayDevice.changeRate
        UPower.displayDevice.changeRate = 0
        fixture.check(limitStat.label === "Time left" && limitStat.value === "2h 17m",
          "with no UPower rate yet the helper's battery reading times what is left")
        UPower.displayDevice.changeRate = upowerRate
        c.dellStatus = savedStatus
        UPower.displayDevice.state = previousState
        fixture.find(panel, "thermalSectionHeader").clicked()
        panel.openFeatures()
        fixture.settle = 2
        fixture.stage = 2
      } else if (fixture.stage === 2) {
        fixture.capture("settings.png")
        fixture.settle = 3
        fixture.stage = 21
      } else if (fixture.stage === 21) {
        var percentage = fixture.find(panel, "percentageSetting")
        input.mouseClick(percentage, percentage.width / 2, percentage.height / 2)
        fixture.check(c.settings.showPercentage && panel.showPercentage, "settings percentage switch updates shared bar state")
        var telemetry = fixture.find(panel, "telemetrySetting")
        input.mouseClick(telemetry, telemetry.width / 2, telemetry.height / 2)
        fixture.check(c.settings.telemetryEnabled && c.settings.telemetryVisible, "optional reading switch enables sampling and presentation together")
        input.mouseClick(telemetry, telemetry.width / 2, telemetry.height / 2)
        fixture.check(!c.settings.telemetryEnabled && !c.settings.telemetryVisible, "optional reading switch stops and hides sampling")
        var flow = fixture.find(panel, "flowSetting")
        input.mouseClick(flow, flow.width / 2, flow.height / 2)
        fixture.check(c.settings.powerFlowEnabled && c.settings.powerFlowVisible, "power flow switch enables sampling and the flow section")
        input.mouseClick(flow, flow.width / 2, flow.height / 2)
        fixture.check(!c.settings.powerFlowEnabled && !c.settings.powerFlowVisible, "power flow switch stops and hides the flow section")
        var historySwitch = fixture.find(panel, "historySetting")
        fixture.check(historySwitch.checked && c.samplingHistory, "battery history is shown by default")
        input.mouseClick(historySwitch, historySwitch.width / 2, historySwitch.height / 2)
        fixture.check(!c.settings.batteryHistoryVisible && !c.samplingHistory && c.usageHistory === null && !panel.historyReady,
          "hiding battery history stops reading and clears it")
        input.mouseClick(historySwitch, historySwitch.width / 2, historySwitch.height / 2)
        fixture.check(c.settings.batteryHistoryVisible && c.samplingHistory, "showing battery history resumes reading")
        c.setFeature("saver", true, false)
        c.setFeature("automation", true, false)
        fixture.find(panel, "advancedSettingsHeader").clicked()
        fixture.settle = 2
        fixture.stage = 3
      } else if (fixture.stage === 3) {
        // FileView loads a new path in the background.
        fixture.check(c.usageHistory !== null && panel.historyReady, "re-shown battery history is read again")
        fixture.check(scroll.scrollable, "expanded settings scroll inside the capped panel")
        fixture.capture("settings-policies.png")
        fixture.settle = 3
        fixture.stage = 30
      } else if (fixture.stage === 30) {
        scroll.contentY = scroll.contentHeight - scroll.height
        fixture.settle = 2
        fixture.stage = 31
      } else if (fixture.stage === 31) {
        fixture.capture("settings-advanced.png")
        fixture.settle = 3
        fixture.stage = 32
      } else if (fixture.stage === 32) {
        c.setFeature("saver", false, false)
        c.setFeature("automation", false, false)
        // A collapse can remove rows while scrolled.
        scroll.contentY = 2000
        fixture.find(panel, "advancedSettingsHeader").clicked()
        fixture.stage = 4
      } else if (fixture.stage === 4) {
        fixture.check(scroll.contentY <= Math.max(0, scroll.contentHeight - scroll.height), "collapsing settings clamps scroll to visible content")
        var percentage = fixture.find(panel, "percentageSetting")
        percentage.forceActiveFocus()
        input.keyClick(Qt.Key_Tab)
        fixture.check(window.activeFocusItem !== percentage && panel.featuresOpen, "Tab stays in settings and moves focus")
        input.keyClick(Qt.Key_Escape)
        fixture.check(!panel.featuresOpen && panel.opened, "Escape returns from settings to battery")
        input.keyClick(Qt.Key_F)
        fixture.check(panel.featuresOpen, "F opens settings from the battery view")
        var back = fixture.find(panel, "settingsBack")
        input.mouseClick(back, back.width / 2, back.height / 2)
        fixture.check(!panel.featuresOpen, "back button returns to the battery view")
        panel.close()
        panel.open()
        fixture.check(!panel.featuresOpen, "reopening returns to everyday power view")
        c.setFeature("telemetry", true, true)
        c.setFeature("batteryDetails", true, true)
        // Held back by the fixture's unknown ownership, so it changes nothing.
        c.setFeature("automation", true, true)
        fixture.settle = 6
        fixture.stage = 36
      } else if (fixture.stage === 36) {
        // The flow is switched on last, on its own, to watch it arrive.
        c.setFeature("powerFlow", true, true)
        // The flow takes its full room at once; the helper's first reading,
        // a second away as on real hardware, only fills it in.
        var flowAtOnce = fixture.find(panel, "flowSection")
        fixture.check(flowAtOnce.visible && panel.powerChain === null && !panel.flowHeld
          && fixture.find(panel, "flowComponents").value === "—" && flowAtOnce.children[0].hint === "Measuring…",
          "power flow shows the moment it is on, with dashes until the first reading")
        fixture.settle = 2
        fixture.stage = 33
      } else if (fixture.stage === 33) {
        var flowWaiting = fixture.find(panel, "flowSection")
        fixture.check(panel.powerChain === null, "the fixture's helper takes a second to measure, like the real one")
        fixture.flowHeight = flowWaiting.height
        fixture.chargeTop = fixture.find(panel, "chargeSection").mapToItem(flowWaiting.parent, 0, 0).y
        fixture.stage = 34
      } else if (fixture.stage === 34) {
        if (!panel.powerChain) return
        fixture.settle = 2
        fixture.stage = 35
      } else if (fixture.stage === 35) {
        var flowLanded = fixture.find(panel, "flowSection")
        fixture.check(flowLanded.height === fixture.flowHeight && fixture.flowHeight > 0
          && fixture.find(panel, "chargeSection").mapToItem(flowLanded.parent, 0, 0).y === fixture.chargeTop
          && flowLanded.children[0].hint === "Estimates",
          "the first reading fills the flow in without moving anything below it")
        fixture.stage = 40
      } else if (fixture.stage === 40) {
        // Everything on, every row closed: the busiest everyday view.
        console.log("EVERYTHING_ON content " + Math.round(scroll.contentHeight) + " of " + Math.round(scroll.height))
        fixture.check(scroll.contentHeight <= scroll.height,
          "with every reading and policy on and the rows closed, the panel still fits without scrolling")
        var policy = fixture.find(panel, "policyRow"), reason = fixture.find(panel, "policyReason")
        fixture.check(policy.visible && policy.summary === "Paused" && reason.visible && reason.text !== "",
          "a held-back policy reads Paused and says why")
        fixture.capture("main-everything.png")
        fixture.settle = 3
        fixture.stage = 41
      } else if (fixture.stage === 41) {
        // Power flow keeps its own section in its original place; the other
        // opt-in readings are summary rows, one open at a time.
        var flowBox = fixture.find(panel, "flowSection"), sensors = fixture.find(panel, "sensorSection")
        var details = fixture.find(panel, "detailsSection")
        var yOf = function(item) { return item.mapToItem(null, 0, 0).y }
        fixture.check(flowBox && flowBox.visible && yOf(fixture.find(panel, "chargeSection")) < yOf(flowBox)
          && yOf(flowBox) < yOf(fixture.find(panel, "historySection")),
          "power flow follows the controls, ahead of the summary rows")
        var comps = fixture.find(panel, "flowComponents")
        fixture.check(fixture.find(panel, "flowSource").value === "35.0 W" && comps.value === "20.0 W"
          && fixture.find(panel, "flowBattery").value === "+15.0 W" && !comps.held && !comps.expanded,
          "the tiles show the adapter, the components and the charge, the breakdown shut")
        fixture.check(sensors.visible && details.visible && !sensors.expanded && !details.expanded
          && sensors.summary !== "" && details.summary !== "",
          "readings switched on in Settings show a live summary without stacking open")
        fixture.find(panel, "flowBreakdownToggle").clicked()
        fixture.find(panel, "sensorSectionHeader").clicked()
        fixture.find(panel, "detailsSectionHeader").clicked()
        fixture.settle = 2
        fixture.stage = 43
      } else if (fixture.stage === 43) {
        fixture.check(fixture.find(panel, "detailsSection").expanded && !fixture.find(panel, "sensorSection").expanded,
          "opening one summary row closes the one that was open")
        fixture.check(fixture.find(panel, "flowComponents").expanded && panel.flowRows.length === 2
          && panel.flowRows[0].label === "CPU package" && panel.flowRows[0].value === "12.0 W" && panel.flowRows[1].label === "Other",
          "the + opens the breakdown, the CPU package whole and no iGPU row without an iGPU reading")
        fixture.capture("main-optional.png")
        fixture.settle = 3
        fixture.stage = 52
      } else if (fixture.stage === 52) {
        // Opened again, the flow shows the last reading at once, dimmed,
        // while the helper measures the next.
        panel.close()
        panel.open()
        var heldComps = fixture.find(panel, "flowComponents")
        fixture.check(panel.powerChain === null && panel.flowHeld && heldComps.held && heldComps.value === "20.0 W"
          && fixture.find(panel, "flowBattery").value === "+15.0 W" && fixture.find(panel, "flowSection").children[0].hint === "Measuring…",
          "reopened, the flow shows the last reading at once, dimmed, until the next lands")
        fixture.settle = 1
        fixture.stage = 54
      } else if (fixture.stage === 54) {
        // The status refresh every open starts has landed by now; the
        // helper's measurement (a second) has not.
        fixture.check(panel.powerChain === null && panel.flowHeld && fixture.find(panel, "flowSection").visible
          && c.lastPowerChain !== null,
          "the open's status refresh keeps the held reading on screen")
        fixture.stage = 53
      } else if (fixture.stage === 53) {
        if (!panel.powerChain) return
        fixture.check(!panel.flowHeld && !fixture.find(panel, "flowComponents").held, "the fresh reading replaces the held one")
        // An old reading, or one from another power source, is not shown again.
        panel.close()
        c.lastPowerChainAt = Date.now() - 10 * 60 * 1000
        panel.open()
        fixture.check(!panel.flowHeld && fixture.find(panel, "flowComponents").value === "—", "a reading over five minutes old is not shown again")
        panel.close()
        c.lastPowerChainAt = Date.now()
        UPower.onBattery = true
        panel.open()
        fixture.check(!panel.flowHeld && fixture.find(panel, "flowSource").value === "unplugged"
          && fixture.find(panel, "flowComponents").value === "—",
          "after the power source changes the old reading is not shown")
        UPower.onBattery = false
        fixture.settle = 3
        fixture.stage = 44
      } else if (fixture.stage === 44) {
        // An Alienware's extras: seven thermal modes, USB options, fan boost.
        fixture.savedStatus = JSON.parse(JSON.stringify(c.status))
        var alien = JSON.parse(JSON.stringify(c.status))
        alien.vendor = "Alienware"
        alien.thermal = {driver: "alienware-wmi", profile: "custom",
          choices: ["low-power", "cool", "quiet", "balanced", "balanced-performance", "performance", "custom"]}
        alien.wmi.usbPowerShare = "Enabled"; alien.wmi.typeCPower = "15W"
        alien.capabilities.usb = true; alien.capabilities.fanBoost = true
        alien.sensors.fans = [{id: "fan1", label: "CPU Fan", boost: 40, rpm: 2300, max: 5000},
                              {id: "fan2", label: "GPU Fan", boost: 80, rpm: 3100, max: 5200}]
        c.updateStatus(JSON.stringify(alien))
        fixture.find(panel, "usbSectionHeader").clicked()
        fixture.settle = 3
        fixture.stage = 45
      } else if (fixture.stage === 45) {
        var usb = fixture.find(panel, "usbSection")
        fixture.check(usb.visible && usb.expanded && usb.summary === "PowerShare on · Type-C 15 W"
          && fixture.find(panel, "usbPowerShareRow").visible,
          "USB options summarise in one row and open to a switch and the Type-C choice")
        fixture.capture("main-alienware.png")
        fixture.find(panel, "thermalSectionHeader").clicked()
        fixture.settle = 3
        fixture.stage = 46
      } else if (fixture.stage === 46) {
        fixture.check(!fixture.find(panel, "usbSection").expanded, "the thermal row closes the USB row")
        fixture.capture("main-alienware-thermal.png")
        fixture.settle = 2
        fixture.stage = 50
      } else if (fixture.stage === 50) {
        c.updateStatus(JSON.stringify(fixture.savedStatus))
        fixture.find(panel, "thermalSectionHeader").clicked()
        // On battery, with an error to report.
        UPower.onBattery = true
        UPower.displayDevice.state = UPowerDeviceState.Discharging
        c.error = "The firmware did not keep the requested mode"
        fixture.settle = 3
        fixture.stage = 47
      } else if (fixture.stage === 47) {
        fixture.check(fixture.find(panel, "limitStat").label === "Time left", "on battery the stats count the time left")
        fixture.capture("main-battery.png")
        fixture.settle = 2
        fixture.stage = 51
      } else if (fixture.stage === 51) {
        c.error = ""
        UPower.onBattery = false
        UPower.displayDevice.state = UPowerDeviceState.Charging
        fixture.settle = 2
        fixture.stage = 48
      } else if (fixture.stage === 48) {
        // Without the helper only the stock battery view and the setup hint
        // remain. Checked and drawn at once: the next status poll restores it.
        c.helperCompatible = false
        fixture.check(panel.helperMissing && !fixture.find(panel, "chargeSection").visible, "a missing helper hides the Dell controls")
        fixture.capture("main-setup.png")
        fixture.settle = 1
        fixture.stage = 49
      } else if (fixture.stage === 49) {
        c.helperCompatible = true
        fixture.settle = 3
        fixture.stage = 42
      } else if (fixture.stage === 42) {
        c.setFeature("telemetry", false, false)
        c.setFeature("powerFlow", false, false)
        c.setFeature("automation", false, false)
        var unsupported = JSON.parse(JSON.stringify(c.status))
        unsupported.capabilities.usb = false; unsupported.capabilities.fanBoost = false
        unsupported.ppd.available = false; unsupported.ppd.choices = []
        unsupported.capabilities.systemProfiles = false
        c.updateStatus(JSON.stringify(unsupported))
        fixture.check(!panel.usbPowerShareReady && !panel.fanBoostAvailable, "unsupported hardware controls disappear")
        c.setFeature("systemProfiles", false, true)
        c.setThermalProfile("quiet")
        fixture.stage = 5
      } else if (fixture.stage === 5 && !c.busy && c.status.thermal.profile === "quiet") {
        fixture.check(true, "unavailable system profiles retain Dell-only thermal selection")
        fixture.finish()
      }
    }
  }
}
