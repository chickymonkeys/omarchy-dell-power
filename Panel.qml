import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "PresentationModel.js" as Presentation

Panel {
  id: root
  moduleName: "io.github.nipsen.dell-power"
  ipcTarget: "io.github.nipsen.dell-power"
  manageIpc: false
  readonly property var service: root.bar && root.bar.shell && typeof root.bar.shell.serviceFor === "function"
    ? root.bar.shell.serviceFor(root.moduleName) : null
  readonly property var powerController: service ? service.controller : null
  property var attachedController: null
  readonly property string panelToken: "panel-" + Date.now() + "-" + Math.random()
  property bool featuresOpen: false
  onFeaturesOpenChanged: { panelScroll.contentY = 0; keyCatcher.forceActiveFocus() }
  readonly property var batteryInfo: powerController ? powerController.batteryInfo : ({ percentage: Math.round(root.batteryFraction * 100) + "%" })
  readonly property var profiles: powerController ? powerController.profiles : []
  readonly property string activeProfile: powerController ? powerController.activeProfile : ""
  property int profileIndex: 0
  property bool cursorActive: false
  readonly property var dellStatus: powerController ? powerController.dellStatus : null
  readonly property bool dellBusy: powerController ? powerController.busy : false
  readonly property bool dellProbed: powerController ? powerController.probed : false
  readonly property string dellError: powerController ? powerController.error : ""
  property bool setupCopied: false
  readonly property var powerChain: powerController && featureShown("powerFlow") ? powerController.powerChain : null
  readonly property var basicBattery: powerController && powerController.status && powerController.status.battery ? powerController.status.battery : ({})
  readonly property string setupCommand: "~/.config/omarchy/plugins/io.github.nipsen.dell-power/install-system.sh"
  readonly property var procEnv: ({ "PATH": "/usr/bin:/bin" })
  readonly property int chargeLimitStep: {
    var v = powerController ? powerController.settings.chargeLimitStep : setting("chargeLimitStep", 5)
    var n = Number(v)
    return isFinite(n) && n > 0 ? Math.min(60, Math.round(n)) : 5
  }
  readonly property bool dellThresholdsReady: capability("thresholds") && featureShown("thresholds") && dellStatus && dellStatus.hasThresholds
  readonly property bool dellWmiReady: capability("charging") && featureShown("charging")
  readonly property bool usbPowerShareReady: capability("usb") && featureShown("usb") && dellStatus && dellStatus.usbPowerShare !== ""
  readonly property bool typeCPowerReady: capability("usb") && featureShown("usb") && dellStatus && dellStatus.typeCPower !== ""
  readonly property string brand: dellStatus ? dellStatus.brand : "Dell"
  readonly property var thermal: dellStatus ? dellStatus.thermal : null
  readonly property var thermalModes: Model.thermalChoices(thermal)
  readonly property bool thermalReady: capability("thermal") && featureShown("thermal") && thermalModes.length > 0
  readonly property var fans: powerController && featureShown("telemetry") ? powerController.fans : []
  readonly property var fanNames: Model.fanNames(fans)
  readonly property var temps: powerController && featureShown("telemetry") ? powerController.temps : []
  readonly property var controlFans: dellStatus ? dellStatus.fans : []
  // Fans the firmware reports without a speed would only render empty rows.
  readonly property bool fansReadable: fans.some(function(f) { return f && f.rpm !== null && f.rpm !== undefined })
  readonly property bool sensorsReady: featureShown("telemetry") && (fansReadable || temps.length > 0)
  readonly property bool fanBoostAvailable: capability("fanBoost") && featureShown("fanBoost")
  readonly property bool helperMissing: powerController !== null && dellProbed && (!powerController.helperCompatible || dellStatus === null)
  readonly property bool profilesReady: featureShown("systemProfiles") && profiles.length > 0
  readonly property bool profilesLinked: !!(powerController && powerController.settings.syncPpd === true && capability("systemProfiles"))
  readonly property bool policiesShown: featureShown("automation") || featureShown("saver") || featureShown("brightness")
  readonly property bool policiesOn: featureEnabled("automation") || featureEnabled("saver")

  // A choice shows as selected the moment it is clicked and settles on the
  // verified state once the helper answers, so chips never flash back to the
  // old value while the action is queued or the status poll is in flight.
  property string pendingProfile: ""
  property string pendingCharge: ""
  property string pendingThermal: ""
  // The one summary row open below the controls; opening another closes it,
  // so optional readings never stack into a wall.
  property string openSection: ""
  // The charge mode under the pointer, described in place of a tooltip.
  property string hoveredCharge: ""
  // How far row highlights reach past the content edge, into the card's
  // padding, so row text stays flush with everything else.
  readonly property real rowBleed: Style.space(8)
  readonly property bool customActive: dellStatus !== null && dellStatus.mode === "Custom"
  // On, but held back: another service owns the profiles, or a requirement,
  // a setting or the hardware stands in the way. Only then does it need words.
  readonly property bool policiesPaused: !!(powerController && policiesOn
    && (powerController.ownership.conflict || !powerController.ownership.known || powerController.policyAttention))

  function capability(name) {
    return !!(powerController && powerController.helperCompatible && powerController.status && powerController.status.capabilities && powerController.status.capabilities[name])
  }
  function featureShown(name) { return powerController ? powerController.featureVisible(name) : false }
  function featureEnabled(name) { return powerController ? powerController.featureEnabled(name) : false }
  function syncAttachment() {
    if (attachedController === powerController) return
    if (attachedController) attachedController.detachPanel(panelToken)
    attachedController = powerController
    if (attachedController) {
      attachedController.attachPanel(panelToken, root)
      attachedController.setPanelOpen(panelToken, opened)
    }
  }
  onPowerControllerChanged: syncAttachment()
  Component.onCompleted: syncAttachment()
  Component.onDestruction: if (attachedController) attachedController.detachPanel(panelToken)
  property bool draggingStart: false
  property bool draggingStop: false
  property int previewStart: -1
  property int previewEnd: -1
  readonly property bool showPercentage: powerController ? powerController.settings.showPercentage === true : setting("showPercentage", false) === true
  // With the percentage shown the button paints a text block wider than an
  // icon, so the open-panel mark takes the painted width instead of the
  // icon-sized fraction of the slot the fallback assumes.
  readonly property real openPanelIndicatorWidth: showPercentage && !button.vertical ? button.glyphPaintedWidth : 0
  readonly property bool batteryPresent: {
    var device = UPower.displayDevice
    return !!(device && device.isPresent)
  }

  function upowerStates() {
    return {
      Charging: UPowerDeviceState.Charging,
      Discharging: UPowerDeviceState.Discharging,
      FullyCharged: UPowerDeviceState.FullyCharged,
      PendingCharge: UPowerDeviceState.PendingCharge
    }
  }

  function selectProfileByDelta(delta) {
    profileIndex = Model.selectProfileIndex(profileIndex, delta, profiles)
  }

  function activateSelectedProfile() {
    if (profileIndex < 0 || profileIndex >= profiles.length) return
    setProfile(profiles[profileIndex])
  }

  function batteryIcon() {
    var device = UPower.displayDevice
    return Model.batteryIcon(device, root.discharging, upowerStates())
  }

  function modeLabel() {
    var device = UPower.displayDevice
    return Model.modeLabel(device, root.discharging, upowerStates())
  }

  function profileIcon(name) {
    return Model.profileIcon(name)
  }

  readonly property bool fullyCharged: {
    var device = UPower.displayDevice
    return device && device.isPresent && device.state === UPowerDeviceState.FullyCharged && !root.chargingPaused
  }
  readonly property bool discharging: {
    var device = UPower.displayDevice
    return !!(device && device.isPresent && UPower.onBattery)
  }
  readonly property bool chargingPaused: {
    var device = UPower.displayDevice
    return Model.chargeThresholdActive(device, root.discharging, upowerStates())
  }
  readonly property bool chargeThresholdActive: chargingPaused && dellStatus !== null && dellStatus.mode === "Custom" && capability("thresholds")
  readonly property bool batteryFull: fullyCharged || (!root.discharging && batteryFraction >= 1)
  readonly property bool batteryFlowIdle: batteryFull || chargingPaused

  // 0..1 charge level, used by the visual progress bar.
  readonly property real batteryFraction: {
    var d = UPower.displayDevice
    return Model.batteryFraction(d)
  }

  readonly property bool charging: {
    var d = UPower.displayDevice
    return d && d.isPresent && !UPower.onBattery && !root.batteryFlowIdle
  }

  readonly property color batteryFillColor: {
    return root.bar ? root.bar.foreground : Commons.Color.foreground
  }
  // The bar's colour and font, safe to read once the bar has gone: the shell
  // tears widgets down after their bar, and the flow runs rebuild their dots
  // whenever their width changes, even then.
  readonly property color ink: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property string inkFont: root.bar ? root.bar.fontFamily : Style.font.family

  // Cute agent-flavored phrases shown in the hero status line, rotated on a
  // timer so the panel feels alive when current is flowing (either direction).
  readonly property var chargingPhrases: [
    "Pumping power",
    "Injecting electrons",
    "Pouring juice",
    "Amassing watts",
    "Hoarding joules",
    "Sucking volts",
    "Topping reserves",
    "Soaking amps",
    "Inhaling kilowatts"
  ]
  readonly property var onBatteryPhrases: [
    "Slurping power",
    "Spending joules",
    "Draining watts",
    "Burning electrons",
    "Sipping juice",
    "Spending coulombs",
    "Bleeding amps",
    "Guzzling volts",
    "Munching reserves"
  ]
  property int phraseIndex: 0

  // Whichever list is "active" given the current power state.
  readonly property var activePhrases: {
    if (fullyCharged) return []
    if (charging) return chargingPhrases
    if (discharging) return onBatteryPhrases
    return []
  }
  readonly property bool rotatingPhrases: activePhrases.length > 0

  readonly property string heroStatusText: {
    if (fullyCharged) return "Fully charged"
    if (rotatingPhrases) return activePhrases[phraseIndex % activePhrases.length]
    return modeLabel()
  }
  readonly property var chargeModes: Presentation.orderedChargeModes(powerController && powerController.status && powerController.status.chargeModes
    ? powerController.status.chargeModes : Model.DELL_MODES)
  readonly property string chargeMode: pendingCharge !== "" ? pendingCharge : (dellStatus ? dellStatus.mode : "")
  readonly property string thermalMode: pendingThermal !== "" ? pendingThermal : (thermal ? thermal.profile : "")
  readonly property string shownProfile: pendingProfile !== "" ? pendingProfile : activeProfile

  function refresh() { if (powerController) powerController.refresh() }
  function openFeatures() { featuresOpen = true; root.open() }
  function setProfile(profile) {
    if (!powerController || pendingProfile !== "") return
    powerController.setProfile(profile)
    if (queued() && profile !== activeProfile) pendingProfile = profile
  }
  function togglePercentage() {
    if (powerController) powerController.setSetting("showPercentage", !showPercentage)
    else {
      root.settings = Object.assign({}, root.settings, { showPercentage: !root.showPercentage })
      if (root.bar && root.bar.shell) root.bar.shell.updateEntryInline(root.moduleName, root.settings)
    }
  }
  function setDellMode(mode) { if (powerController) powerController.setChargeMode(mode) }
  // Primarily AC Use is the battery protection mode: choosing it captures the
  // previous mode and thresholds so it can be undone with Restore.
  function chooseChargeMode(mode) {
    if (!powerController || !dellStatus || mode === dellStatus.mode || pendingCharge !== "") return
    var t = powerController.status ? powerController.status.thresholds : null
    if (mode === "PrimAcUse" && t && t.start !== null && t.end !== null) powerController.enableProtection()
    else setDellMode(mode)
    if (queued()) pendingCharge = mode
  }
  function setUsbPowerShare() { if (powerController) powerController.setUsbPowerShare() }
  function setDellTypeCPower(value) { if (powerController) powerController.setTypeCPower(value) }
  function setThermalProfile(name) {
    if (!powerController || pendingThermal !== "") return
    powerController.setThermalProfile(name)
    if (queued() && thermal && name !== thermal.profile) pendingThermal = name
  }
  function setFanBoost(group, percent) { if (powerController) powerController.setFanBoost(group, percent) }
  function queued() { return !!(powerController && (powerController.busy || powerController.queue.length > 0)) }
  function clearPending() { pendingProfile = ""; pendingCharge = ""; pendingThermal = "" }
  function applying(features) {
    var a = powerController && powerController.busy ? powerController.currentAction : null
    return !!(a && features.indexOf(a.feature) >= 0)
  }
  function sectionHint(feature, pending, features) {
    if (!featureEnabled(feature)) return "Off in settings"
    return pending !== "" || applying(features) ? "Applying…" : ""
  }

  // ---------- Charge thresholds on the battery bar ----------

  function effStart() {
    return previewStart >= 0 ? previewStart : (dellThresholdsReady && dellStatus ? dellStatus.start : 50)
  }

  function effEnd() {
    return previewEnd >= 0 ? previewEnd : (dellThresholdsReady && dellStatus ? dellStatus.end : 80)
  }

  function applyDellStart(value) {
    if (powerController) powerController.setThresholds(value, Model.dellClampEnd(effEnd(), value))
  }

  function applyDellEnd(value) {
    if (powerController) powerController.setThresholds(Math.min(effStart(), value - Model.DELL_GAP), value)
  }

  function thresholdTickText() {
    if (customActive) return "Charges from " + effStart() + "% to " + effEnd() + "%"
    return "Drag a marker to charge from " + effStart() + "% to " + effEnd() + "% (Custom)"
  }

  // ---------- Time left / to full / to limit ----------

  // Where the firmware stops charging: the stop threshold in Custom mode, 100%
  // in the modes that charge fully, null when nothing reports it.
  readonly property var chargeTarget: Model.chargeTargetPercent(dellStatus)
  // The battery itself says which way the charge flows: a load bigger than the
  // adapter drains it while UPower still reports AC power.
  readonly property bool batteryDraining: {
    var d = UPower.displayDevice
    return root.discharging || !!(d && d.isPresent && d.state === UPowerDeviceState.Discharging)
  }

  function timeStatLabel() {
    if (batteryDraining) return "Time left"
    return chargeTarget !== null && chargeTarget < 100 ? "Time to limit" : "Time to full"
  }

  // Omarchy's own estimate counts to the kernel's stop threshold whichever
  // mode is active, so it stands in only for the time left, or when the helper
  // reports no charge mode at all; it is read only without the helper's
  // battery and charge mode (Controller.helperBattery).
  function timeStatValue() {
    var d = UPower.displayDevice
    var t = Model.batteryTimeText(d, upowerStates(), chargeTarget)
    // UPower's rate can lag a change of power by tens of seconds; the helper
    // reads the battery's own, as Omarchy's estimate does.
    var rate = basicBattery.rateW
    if (t === "" && d && typeof rate === "number")
      t = Model.batteryTimeText({isPresent: d.isPresent, energy: d.energy, energyCapacity: d.energyCapacity,
        changeRate: rate, state: d.state}, upowerStates(), chargeTarget)
    if (t !== "") return t
    if (batteryDraining || !dellStatus || dellStatus.mode === "") return batteryInfo.time || "—"
    return "—"
  }

  // ---------- Power flow chain ----------

  // The flow shows from the moment the panel opens, at its full size. The
  // helper measures for about a second, so until its reading lands the
  // tiles show the last one, dimmed, if it is under five minutes old and
  // the laptop is still on the same power; otherwise dashes.
  readonly property bool flowShown: !!(powerController && powerController.flowAvailable)
  property var heldChain: null
  readonly property var flowChain: powerChain ? powerChain
    : (heldChain && (heldChain.source === "battery") === UPower.onBattery ? heldChain : null)
  readonly property bool flowHeld: powerChain === null && flowChain !== null
  readonly property bool flowOnBattery: flowChain ? flowChain.source === "battery" : UPower.onBattery
  onPowerChainChanged: if (powerChain) heldChain = null
  onFlowShownChanged: if (!flowShown) heldChain = null
  function holdLastFlow() {
    var c = powerController
    heldChain = c && c.lastPowerChain && Date.now() - c.lastPowerChainAt < 5 * 60 * 1000 ? c.lastPowerChain : null
  }

  function sourceIcon() {
    if (!flowChain) return "\uf1e6"
    if (flowChain.source === "typec") return "\uf287"
    return "\uf1e6"
  }

  function signedWatt(w) {
    if (w === null || w === undefined || !isFinite(w)) return "—"
    var abs = Math.abs(w)
    if (abs < 0.05) return "0.0 W"
    return (w > 0 ? "+" : "−") + abs.toFixed(1) + " W"
  }

  function plainWatt(w) {
    if (w === null || w === undefined || !isFinite(w)) return "—"
    return w.toFixed(1) + " W"
  }

  // Battery node sub-line: pack voltage and current (+ in, − out, same
  // convention as signedWatt). One decimal on the amps: two overflow the
  // third-width tile when the minus sign shows up.
  function batterySubText() {
    if (!flowChain) return ""
    var parts = []
    if (flowChain.packV !== null) parts.push(flowChain.packV.toFixed(2) + " V")
    if (flowChain.packA !== null) {
      var a = flowChain.packA
      var sign = a > 0.005 ? "+" : (a < -0.005 ? "−" : "")
      parts.push(sign + Math.abs(a).toFixed(1) + " A")
    }
    return parts.join(" · ")
  }

  function sourceFlowDir() {
    if (!flowChain) return "none"
    return flowChain.source === "battery" ? "none" : "right"
  }

  // The Components tile's breakdown. iGPU and RAM only where the CPU
  // reports them (an iGPU domain, RAPL dram): without the iGPU the package
  // total cannot be split, and without dram memory is part of "Other".
  readonly property var flowRows: {
    var c = flowChain
    var split = !!(c && c.igpuW !== null)
    var list = [{
      label: split ? "CPU" : "CPU package",
      value: c && c.cpuW !== null ? plainWatt(c.cpuW - (split ? c.igpuW : 0)) : "—"
    }]
    if (split) list.push({ label: "iGPU", value: plainWatt(c.igpuW) })
    if (c && c.ramW !== null) list.push({ label: "RAM", value: plainWatt(c.ramW) })
    list.push({ label: "Other", value: c ? plainWatt(c.screenW) : "—" })
    return list
  }

  function batteryFlowDir() {
    if (!flowChain || flowChain.batteryW === null) return "none"
    if (flowChain.batteryW > 0.5) return "right"
    if (flowChain.batteryW < -0.5) return "left"
    return "none"
  }

  // ---------- Battery history ----------

  // What Omarchy's battery service recorded, read by the controller while
  // this panel is open; null hides the section (no file, or Omarchy < 4.6).
  readonly property var usageHistory: powerController && featureShown("batteryHistory") ? powerController.usageHistory : null
  readonly property bool historyReady: usageHistory !== null && batteryPresent
  readonly property var usage: Model.usageChart(usageHistory ? usageHistory.hours : null,
    usageHistory ? usageHistory.at : 0, Math.round(batteryFraction * 1000) / 10)
  function historySummary() {
    if (usage.measured === 0) return "Nothing recorded"
    return Model.usageDurationText(usage.screen) + " screen on · " + Math.round(usage.used) + "% used"
  }

  // ---------- Collapsed-row summaries ----------

  function sensorSummary() {
    var hottest = null
    for (var i = 0; i < temps.length; i++) if (temps[i] && (hottest === null || temps[i].c > hottest)) hottest = temps[i].c
    var spinning = fans.filter(function(f) { return f && f.rpm !== null && f.rpm !== undefined })
    var parts = []
    if (hottest !== null) parts.push(hottest + "°C")
    if (spinning.length) parts.push(Math.max.apply(null, spinning.map(function(f) { return f.rpm })) + " rpm")
    return parts.join(" · ")
  }
  function boostSummary() {
    var parts = []
    var cpu = Model.groupBoost(controlFans, "cpu"), gpu = Model.groupBoost(controlFans, "gpu")
    if (cpu !== null) parts.push("CPU " + Model.boostPercent(cpu) + "%")
    if (gpu !== null) parts.push("GPU " + Model.boostPercent(gpu) + "%")
    return parts.join(" · ")
  }
  function policySummary() {
    if (!powerController || !policiesOn) return "Off"
    return policiesPaused ? "Paused" : "On"
  }
  function usbSummary() {
    var parts = []
    if (usbPowerShareReady) parts.push("PowerShare " + (dellStatus.usbPowerShare === "Enabled" ? "on" : "off"))
    if (typeCPowerReady) parts.push("Type-C " + String(dellStatus.typeCPower).replace("W", " W"))
    return parts.join(" · ")
  }

  onOpenedChanged: {
    if (opened) holdLastFlow()
    else heldChain = null
    if (powerController) powerController.setPanelOpen(panelToken, opened)
    if (!opened) { featuresOpen = false; previewStart = -1; previewEnd = -1; draggingStart = false; draggingStop = false }
    if (opened) {
      if (!batteryPresent) { close(); return }
      refresh()
      var idx = profiles.indexOf(activeProfile)
      profileIndex = idx >= 0 ? idx : 0
      cursorActive = false
    }
  }
  Connections {
    target: root.powerController
    function onProfilesChanged() { root.profileIndex = Model.clampIndex(root.profileIndex, root.profiles.length) }
    function onActiveProfileChanged() {
      if (root.activeProfile === root.pendingProfile) root.pendingProfile = ""
      if (!root.cursorActive) {
        var idx = root.profiles.indexOf(root.activeProfile)
        if (idx >= 0) root.profileIndex = idx
      }
    }
    function onDellStatusChanged() {
      if (root.dellStatus && root.dellStatus.mode === root.pendingCharge) root.pendingCharge = ""
      if (root.thermal && root.thermal.profile === root.pendingThermal) root.pendingThermal = ""
    }
    function onBusyChanged() { if (!root.powerController.busy && !root.powerController.queue.length) pendingGrace.restart() }
    function onErrorChanged() { if (root.powerController.error) root.clearPending() }
  }
  // Settles pending choices that the verified state did not confirm, such as
  // a cancelled authorization or a firmware refusal.
  Timer { id: pendingGrace; interval: 2000; onTriggered: if (!root.queued()) root.clearPending() }

  onBatteryPresentChanged: if (!batteryPresent) close()

  visible: batteryPresent
  implicitWidth: batteryPresent ? button.implicitWidth : 0
  implicitHeight: batteryPresent ? button.implicitHeight : 0

  Process {
    id: setupCopyProc
    clearEnvironment: true
    environment: root.procEnv
    // No deadline here: wl-copy forks and must keep running to serve the
    // paste; killing it would drop the clipboard content.
    command: ["/usr/bin/wl-copy", root.setupCommand]
    onExited: {
      root.setupCopied = true
      setupCopiedTimer.restart()
    }
  }

  Timer {
    id: setupCopiedTimer
    interval: 1500
    onTriggered: root.setupCopied = false
  }

  // Rotate the status phrase while the panel is open and we're in a
  // rotating state (charging or on battery). The text swap is wrapped in a
  // fade so the changeover reads as one organism rather than a hard cut.
  Timer {
    id: phraseTimer
    interval: 2800
    running: root.opened && root.rotatingPhrases
    repeat: true
    triggeredOnStart: false
    onTriggered: phraseSwap.restart()
  }

  SequentialAnimation {
    id: phraseSwap
    PropertyAnimation {
      target: heroStatus; property: "opacity"
      to: 0.0; duration: Style.duration(150); easing.type: Easing.OutCubic
    }
    ScriptAction {
      script: {
        var n = root.activePhrases.length
        if (n > 0) root.phraseIndex = (root.phraseIndex + 1) % n
      }
    }
    PropertyAnimation {
      target: heroStatus; property: "opacity"
      to: 1.0; duration: Style.duration(200); easing.type: Easing.OutCubic
    }
  }

  // If we leave a rotating state mid-swap, halt the animation and snap back
  // to full opacity so "FULLY CHARGED" is legible immediately rather than
  // appearing dimmed.
  Connections {
    target: root
    function onRotatingPhrasesChanged() {
      if (!root.rotatingPhrases) {
        phraseSwap.stop()
        heroStatus.opacity = 1.0
      }
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.batteryIcon()
    labelText: root.showPercentage && !vertical ? Math.round(root.batteryFraction * 100) + "%" : ""
    slotSize: Style.bar.iconSlot * (root.showPercentage && !vertical ? 2 : 1)
    tooltipText: ""
    onPressed: function(b) {
      if (!root.batteryPresent) return
      if (b === Qt.RightButton) root.togglePercentage()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    objectName: "powerPopup"
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened && root.batteryPresent
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(380))
    // Capped so an expanded settings page scrolls inside a panel of
    // comfortable height instead of running the full height of the screen.
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(720))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (root.featuresOpen) {
          panelScroll.contentY = Math.max(0, Math.min(panelScroll.contentHeight - panelScroll.height, panelScroll.contentY + (dy || dx) * Style.space(36)))
          return
        }
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dx !== 0) root.selectProfileByDelta(dx)
        else if (dy !== 0) root.selectProfileByDelta(dy)
      }
      onActivateRequested: if (!root.featuresOpen && root.cursorActive) root.activateSelectedProfile()
      onCloseRequested: if (root.featuresOpen) root.featuresOpen = false; else root.close()
      onTabRequested: function(direction) {
        if (!root.featuresOpen) { root.switchPanel(direction); return }
        var focused = (keyCatcher.Window.window ? keyCatcher.Window.window.activeFocusItem : null) || keyCatcher
        var next = focused.nextItemInFocusChain(direction > 0)
        if (next) next.forceActiveFocus(Qt.TabFocusReason)
      }
      onTextKey: function(t) { if (t === "f" || t === "F") root.featuresOpen = !root.featuresOpen }

      Connections {
        target: keyCatcher.Window.window
        function onActiveFocusItemChanged() {
          if (!root.featuresOpen || !target.activeFocusItem) return
          var item = target.activeFocusItem
          var pos = item.mapToItem(column, 0, 0)
          if (pos.y < panelScroll.contentY) panelScroll.contentY = pos.y
          else if (pos.y + item.height > panelScroll.contentY + panelScroll.height)
            panelScroll.contentY = pos.y + item.height - panelScroll.height
          panelScroll.clampScroll()
        }
      }

      Flickable {
        id: panelScroll
        objectName: "panelScroll"
        anchors.fill: parent
        // Reach into the card padding so row highlights can bleed past the
        // content edge; the column below steps back in by the same amount.
        anchors.leftMargin: -root.rowBleed
        anchors.rightMargin: -root.rowBleed
        clip: true
        contentWidth: width
        contentHeight: column.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        readonly property bool scrollable: contentHeight > height + 1
        function clampScroll() { contentY = Math.max(0, Math.min(contentY, Math.max(0, contentHeight - height))) }
        onContentHeightChanged: clampScroll()
        onHeightChanged: clampScroll()
      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.rowBleed
        // Leave the scroll indicator its own gutter instead of drawing over controls.
        anchors.rightMargin: root.rowBleed + (panelScroll.scrollable ? Style.space(10) : 0)
        spacing: Style.space(14)

        FeaturesPage {
          width: parent.width
          visible: root.featuresOpen
          objectName: "settingsPage"
          controller: root.powerController
          bar: root.bar
          onBack: root.featuresOpen = false
        }
        Column {
          id: mainContent
          width: parent.width
          spacing: Style.space(14)
          visible: !root.featuresOpen

        // ---------- Hero: battery icon · title/status · percentage ----------
        Item {
          width: parent.width
          implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, heroPercent.implicitHeight)

          Text {
            id: heroIcon
            textFormat: Text.PlainText
            text: root.batteryIcon()
            color: root.bar.foreground
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.display
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter

            Behavior on color { ColorAnimation { duration: Style.duration(200) } }
          }

          Column {
            id: heroLabels
            anchors.left: heroIcon.right
            anchors.leftMargin: Style.space(14)
            anchors.right: heroPercent.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              text: "Battery"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            Text {
              id: heroStatus
              textFormat: Text.PlainText
              text: root.heroStatusText.toUpperCase()
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
              elide: Text.ElideRight
              width: parent.width
            }
          }

          Text {
            id: heroPercent
            objectName: "heroPercent"
            textFormat: Text.PlainText
            // UPower's, as the bar's label: the panel's other readings are
            // only refreshed while it is open, so they land after it opens.
            text: root.batteryPresent ? Math.round(root.batteryFraction * 100) + "%" : "—"
            color: root.bar.foreground
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.displayLarge
            font.bold: true
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter

            Behavior on color { ColorAnimation { duration: Style.duration(200) } }
          }
        }

        // ---------- Battery progress bar ----------
        // The charge thresholds are drawn directly on the bar (accent zone
        // between start and stop, ticks at both ends). Drag a tick to adjust
        // the threshold — the helper switches the charge mode to Custom
        // automatically, so a dimmed (inactive) zone comes alive on first drag.
        Item {
          id: batteryBar
          width: parent.width
          implicitHeight: Style.space(12)
          // The limit is drawn where it means something: always in Custom,
          // and as a faint preview while the pointer is on the bar, since
          // dragging a marker there switches to Custom.
          readonly property real limitOpacity: !root.dellThresholdsReady ? 0
            : (root.customActive || root.draggingStart || root.draggingStop ? 1
              : (barMouse.containsMouse ? 0.5 : 0))

          Rectangle {
            id: barTrack
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            height: Style.space(8)
            radius: height / 2
            color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.12)
          }

          Rectangle {
            id: thresholdZone
            x: barTrack.width * root.effStart() / 100
            width: Math.max(0, barTrack.width * (root.effEnd() - root.effStart()) / 100)
            anchors.verticalCenter: barTrack.verticalCenter
            height: barTrack.height
            radius: barTrack.radius
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
            visible: opacity > 0
            opacity: batteryBar.limitOpacity
            Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          }

          Rectangle {
            id: barFill
            anchors.left: barTrack.left
            anchors.verticalCenter: barTrack.verticalCenter
            height: barTrack.height
            radius: barTrack.radius
            color: root.batteryFillColor
            width: Math.max(barTrack.height, barTrack.width * root.batteryFraction)

            Behavior on width { NumberAnimation { duration: Style.duration(320); easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: Style.duration(220) } }

            // Subtle pulse while charging — visible signal that energy is flowing in.
            SequentialAnimation on opacity {
              running: root.charging && !root.fullyCharged && root.opened && !Style.reduceMotion
              loops: Animation.Infinite
              alwaysRunToEnd: true
              NumberAnimation { from: 1.0; to: 0.55; duration: Style.duration(950); easing.type: Easing.InOutSine }
              NumberAnimation { from: 0.55; to: 1.0; duration: Style.duration(950); easing.type: Easing.InOutSine }
            }
          }

          Rectangle {
            id: startTick
            visible: opacity > 0
            width: Math.max(2, Style.space(3))
            x: Math.round(barTrack.width * root.effStart() / 100 - width / 2)
            height: barTrack.height + Style.space(8)
            anchors.verticalCenter: barTrack.verticalCenter
            radius: width / 2
            color: Commons.Color.accent
            opacity: batteryBar.limitOpacity
            Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          }

          Rectangle {
            id: stopTick
            objectName: "stopTick"
            visible: opacity > 0
            width: Math.max(2, Style.space(3))
            x: Math.round(barTrack.width * root.effEnd() / 100 - width / 2)
            height: barTrack.height + Style.space(8)
            anchors.verticalCenter: barTrack.verticalCenter
            radius: width / 2
            color: Commons.Color.accent
            opacity: batteryBar.limitOpacity
            Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          }

          MouseArea {
            id: barMouse
            objectName: "thresholdMouse"
            anchors.fill: parent
            anchors.topMargin: -Style.space(6)
            anchors.bottomMargin: -Style.space(6)
            hoverEnabled: true
            // Keep the pointer while dragging a marker inside the scrollable panel.
            preventStealing: root.draggingStart || root.draggingStop
            property string hoverText: ""
            property string hoverTick: ""

            function tickNear(x) {
              if (!root.dellThresholdsReady) return ""
              var sx = barTrack.width * root.effStart() / 100
              var ex = barTrack.width * root.effEnd() / 100
              if (Math.abs(x - ex) <= 12) return "end"
              if (Math.abs(x - sx) <= 12) return "start"
              return ""
            }

            function updateHover() {
              if (root.draggingStart || root.draggingStop) {
                hoverTick = root.draggingStop ? "end" : "start"
                hoverText = root.draggingStop
                  ? "Stops charging at " + root.effEnd() + "%"
                  : "Starts charging at " + root.effStart() + "%"
                return
              }
              if (!containsMouse) {
                hoverTick = ""
                hoverText = ""
                return
              }
              var t = tickNear(mouseX)
              if (t === "end") {
                hoverTick = "end"
                hoverText = "Stops charging at " + root.effEnd() + "%"
              } else if (t === "start") {
                hoverTick = "start"
                hoverText = "Starts charging at " + root.effStart() + "%"
              } else if (root.dellThresholdsReady) {
                hoverTick = ""
                hoverText = root.thresholdTickText()
              } else {
                hoverTick = ""
                hoverText = ""
              }
            }

            cursorShape: root.dellThresholdsReady && root.featureEnabled("thresholds") && root.featureEnabled("charging") && tickNear(mouseX) !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor

            onPressed: function(mouse) {
              if (root.dellBusy || !root.featureEnabled("thresholds") || !root.featureEnabled("charging")) return
              var t = tickNear(mouse.x)
              if (t === "end") {
                root.draggingStop = true
                root.previewEnd = root.effEnd()
              } else if (t === "start") {
                root.draggingStart = true
                root.previewStart = root.effStart()
              }
              updateHover()
            }

            onPositionChanged: function(mouse) {
              if (root.draggingStart || root.draggingStop) {
                var pct = Math.max(0, Math.min(100, mouse.x / barTrack.width * 100))
                var snapped = Math.round(pct / root.chargeLimitStep) * root.chargeLimitStep
                if (root.draggingStop) {
                  root.previewEnd = Model.dellClampEnd(snapped, root.effStart())
                } else if (root.draggingStart) {
                  root.previewStart = Model.dellClampStart(Math.min(snapped, root.effEnd() - Model.DELL_GAP))
                }
              }
              updateHover()
            }

            onReleased: function() {
              if (root.draggingStop) {
                root.draggingStop = false
                var v = root.previewEnd
                root.previewEnd = -1
                if (root.dellStatus && (v !== root.dellStatus.end || root.dellStatus.mode !== "Custom")) root.applyDellEnd(v)
              }
              if (root.draggingStart) {
                root.draggingStart = false
                var s = root.previewStart
                root.previewStart = -1
                if (root.dellStatus && (s !== root.dellStatus.start || root.dellStatus.mode !== "Custom")) root.applyDellStart(s)
              }
              updateHover()
            }

            onCanceled: {
              root.draggingStart = false; root.draggingStop = false
              root.previewStart = -1; root.previewEnd = -1
              updateHover()
            }
            onHoveredChanged: updateHover()
          }

          // Tooltip rendered inside the panel (the bar's own tooltip system
          // only anchors items that live in the bar window, not in panels).
          Rectangle {
            id: thresholdTip
            visible: barMouse.hoverText !== ""
            z: 5
            y: -height - Style.space(6)
            x: {
              var tickPct = barMouse.hoverTick === "start" ? root.effStart()
                : barMouse.hoverTick === "end" ? root.effEnd()
                : (barMouse.containsMouse ? barMouse.mouseX / barTrack.width * 100 : 50)
              var cx = barTrack.width * tickPct / 100
              return Math.max(0, Math.min(parent.width - width, cx - width / 2))
            }
            // Wraps instead of running past the panel edge on the long inactive hint.
            width: Math.min(parent.width, thresholdTipLabel.implicitWidth + 14)
            height: thresholdTipLabel.implicitHeight + 8
            radius: Math.max(2, Style.cornerRadius)
            color: Commons.Color.tooltip.background
            border.width: 1
            border.color: Commons.Color.tooltip.border

            Text {
              id: thresholdTipLabel
              anchors.centerIn: parent
              width: Math.min(implicitWidth, thresholdTip.parent.width - 14)
              wrapMode: Text.WordWrap
              textFormat: Text.PlainText
              text: barMouse.hoverText
              color: Commons.Color.tooltip.text
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        Text {
          visible: root.dellError !== ""
          textFormat: Text.PlainText
          text: root.dellError
          color: Commons.Color.urgent
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
          width: parent.width
        }

        // ---------- Stats ----------
        // Visibility is intentionally only gated by "we've ever loaded data" so
        // the section never collapses mid-transition. fullyCharged is *not* part
        // of the condition: UPower briefly reports FullyCharged on plug-in when
        // the battery sits above the charge-control start threshold, and we
        // refuse to flicker the whole panel for that ~1s window.
        Row {
          visible: root.powerController ? root.powerController.batteryLoaded : root.batteryInfo.percentage !== undefined
          width: parent.width
          spacing: Style.space(20)

          Column {
            width: (parent.width - parent.spacing) / 2
            spacing: Style.spacing.labelGap
            // Energy stored right now; full and design capacity live in
            // Battery Details.
            InfoPair {
              objectName: "capacityStat"
              label: "Current capacity"
              value: Presentation.energyText(UPower.displayDevice && UPower.displayDevice.isPresent ? UPower.displayDevice.energy : null)
            }
            InfoPair { label: "Charge cycles"; value: root.basicBattery.cycleCount !== null && root.basicBattery.cycleCount !== undefined ? String(Math.round(root.basicBattery.cycleCount)) : (root.batteryInfo.cycles || "—") }
          }

          Column {
            width: (parent.width - parent.spacing) / 2
            spacing: Style.spacing.labelGap
            // Any pause names what limits the charge: the Custom thresholds,
            // or the mode itself when another mode stopped charging.
            InfoPair {
              objectName: "limitStat"
              label: root.chargingPaused ? "Charge limit" : root.timeStatLabel()
              value: root.chargingPaused
                ? (root.chargeThresholdActive && root.dellThresholdsReady && root.dellStatus
                  ? (root.dellStatus.start + "-" + root.dellStatus.end + "%")
                  : (root.dellStatus && root.dellStatus.mode
                    ? (root.dellStatus.mode === "PrimAcUse" ? "AC" : root.dellStatus.mode)
                    : (root.batteryInfo.threshold || "-")))
                : (root.batteryFlowIdle ? "-" : root.timeStatValue())
            }
            // An active Custom limit holds the charge; any other pause (another
            // mode's ceiling, the firmware) is reported as paused.
            InfoPair {
              label: root.chargingPaused ? "Battery state" : (root.discharging ? "Discharging" : "Charging")
              value: root.chargingPaused ? (root.chargeThresholdActive ? "Holding" : "Paused")
                : (root.batteryFull ? "-"
                  : (root.powerChain && root.powerChain.batteryW !== null
                    ? root.signedWatt(root.powerChain.batteryW)
                    : (Presentation.rateText(root.basicBattery.rateW) || root.batteryInfo.rate || "")))
            }
          }
        }

        // ---------- Power profile picker ----------
        PanelSeparator {
          foreground: root.bar.foreground
          visible: root.profilesReady || root.thermalReady
        }

        Column {
          width: parent.width
          spacing: Style.space(10)
          visible: root.profilesReady || root.thermalReady

          SectionHeader {
            visible: root.profilesReady
            text: "POWER PROFILE"
            hint: root.sectionHint("systemProfiles", root.pendingProfile, ["systemProfiles"])
          }

          Column {
            width: parent.width
            spacing: Style.space(4)

            Row {
              id: profileRow
              width: parent.width
              spacing: Style.space(6)
              visible: root.profilesReady

              // Whole pixels, the last chip taking the remainder, so every
              // border lands on a pixel and the row ends flush.
              function cellWidth(i) {
                var n = Math.max(1, root.profiles.length)
                var base = Math.floor((width - spacing * (n - 1)) / n)
                return i === n - 1 ? width - (n - 1) * (base + spacing) : base
              }

              // Counted rather than listed: delegates keep their place and hover
              // state when the controller republishes the same profiles.
              Repeater {
                model: root.profiles.length
                Button {
                  required property int index
                  readonly property string modelData: root.profiles[index] || ""
                  objectName: "profile-" + modelData
                  width: profileRow.cellWidth(index)
                  iconText: root.profileIcon(modelData)
                  iconSize: Style.font.title
                  text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                  fontSize: Style.font.bodySmall
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  horizontalPadding: Style.spacing.controlPaddingX
                  verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
                  bordered: true
                  enabled: root.featureEnabled("systemProfiles")
                  opacity: enabled ? 1 : 0.5
                  active: root.shownProfile === modelData
                  hasCursor: root.cursorActive && root.profileIndex === index
                  onClicked: root.setProfile(modelData)
                  onHovered: function(h) {
                    if (h) {
                      root.cursorActive = true
                      root.profileIndex = index
                    }
                  }
                }
              }
            }

            // Thermal mode (firmware modes power-profiles-daemon cannot reach)
            MoreRow {
              objectName: "thermalSection"
              title: root.brand + " Thermal Mode"
              summary: root.featureEnabled("thermal")
                ? Model.thermalLabel(root.thermalMode) + (root.profilesLinked && root.profilesReady ? " · Linked" : "")
                : "Off in settings"
              visible: root.thermalReady

              ChoiceFlow {
                id: thermalGrid
                columns: 2
                count: root.thermalModes.length

                Repeater {
                  model: root.thermalModes.length
                  Button {
                    required property int index
                    readonly property string modelData: root.thermalModes[index] || ""
                    width: thermalGrid.cellWidth(index)
                    iconText: Model.thermalIcon(String(modelData))
                    // A step lighter than the profile chips above: a refinement.
                    iconSize: Style.font.body
                    text: Model.thermalLabel(String(modelData))
                    fontSize: Style.font.bodySmall
                    foreground: root.bar.foreground
                    fontFamily: root.bar.fontFamily
                    horizontalPadding: Style.spacing.controlPaddingX
                    verticalPadding: Style.spacing.controlPaddingY
                    bordered: true
                    enabled: root.featureEnabled("thermal")
                    opacity: enabled ? 1 : 0.5
                    active: root.thermalMode === modelData
                    tooltipText: Model.thermalTip(String(modelData))
                    onClicked: root.setThermalProfile(String(modelData))
                  }
                }
              }
              Caption {
                visible: root.profilesLinked && root.profilesReady
                text: "Linked: also sets the matching power profile."
              }
            }
          }
        }

        // ---------- Setup hint (helper not installed yet) ----------
        PanelSeparator {
          foreground: root.bar.foreground
          visible: root.helperMissing
        }

        Column {
          width: parent.width
          spacing: Style.space(6)
          visible: root.helperMissing

          PanelSectionHeader {
            text: root.brand.toUpperCase() + " SETUP"
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
          }

          Text {
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: powerController && powerController.helperOutdated
              ? "The system helper needs an update for this version — run this once in a terminal:"
              : "Charge modes, thresholds, USB options and power flow need the system helper — run this once in a terminal:"
            color: Qt.darker(root.bar.foreground, 1.4)
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.caption
          }

          Rectangle {
            width: parent.width
            implicitHeight: setupCmdText.implicitHeight + Style.space(10)
            radius: Math.max(2, Style.cornerRadius)
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, setupCmdMouse.containsMouse ? 0.6 : 0.3)

            Text {
              id: setupCmdText
              anchors.centerIn: parent
              width: parent.width - Style.space(10)
              wrapMode: Text.WrapAnywhere
              textFormat: Text.PlainText
              text: root.setupCopied ? "Copied — paste it in a terminal" : root.setupCommand
              color: root.bar.foreground
              opacity: root.setupCopied ? 0.6 : 1
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
            }

            MouseArea {
              id: setupCmdMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: if (!setupCopyProc.running) setupCopyProc.running = true
            }
          }
        }

        // ---------- Dell charge mode ----------
        PanelSeparator {
          foreground: root.bar.foreground
          visible: root.dellWmiReady
        }

        Column {
          objectName: "chargeSection"
          width: parent.width
          spacing: Style.space(10)
          visible: root.dellWmiReady

          SectionHeader {
            id: chargeHeader
            text: "CHARGE MODE"
            hint: root.sectionHint("charging", root.pendingCharge, ["charging", "thresholds"])

            // Primarily AC keeps what it replaced. Undoing it is the section's
            // one secondary action, so it sits on the header line, where the
            // status hint would be; while something applies, the hint wins.
            Button {
              objectName: "restoreProtection"
              anchors.right: parent.right
              // Text flush with the content edge; the hover fill takes the bleed.
              anchors.rightMargin: -horizontalPadding
              anchors.verticalCenter: parent.verticalCenter
              horizontalPadding: Style.space(6)
              verticalPadding: Style.space(2)
              visible: chargeHeader.hint === "" && !!(root.powerController && root.powerController.protectionSnapshot)
              iconText: "\uf0e2"
              iconSize: Style.font.caption
              text: Presentation.restoreText(root.powerController && root.powerController.protectionSnapshot
                ? root.powerController.protectionSnapshot.before : null)
              fontSize: Style.font.caption
              enabled: !root.dellBusy && root.powerController && root.powerController.helperCompatible
              foreground: root.bar.foreground
              fontFamily: root.bar.fontFamily
              onClicked: root.powerController.restoreProtection()
            }
          }

          Row {
            id: modeRow
            width: parent.width
            spacing: Style.space(6)

            function cellWidth(i) {
              var n = Math.max(1, root.chargeModes.length)
              var base = Math.floor((width - spacing * (n - 1)) / n)
              return i === n - 1 ? width - (n - 1) * (base + spacing) : base
            }

            Repeater {
              model: root.chargeModes.length
              Button {
                required property int index
                readonly property string modelData: root.chargeModes[index] || ""
                objectName: "charge-" + modelData
                width: modeRow.cellWidth(index)
                text: modelData === "PrimAcUse" ? "AC" : modelData
                fontSize: Style.font.bodySmall
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                // Five across: room for the label rather than for padding.
                horizontalPadding: Style.space(4)
                verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
                bordered: true
                enabled: root.featureEnabled("charging")
                opacity: enabled ? 1 : 0.5
                active: root.chargeMode === modelData
                onClicked: root.chooseChargeMode(modelData)
                onHovered: function(h) {
                  if (h) root.hoveredCharge = modelData
                  else if (root.hoveredCharge === modelData) root.hoveredCharge = ""
                }
              }
            }
          }

          // What the mode under the pointer does, or else the chosen one, in
          // a fixed line so its meaning never hides behind a tooltip.
          Caption {
            objectName: "chargeModeCaption"
            visible: text !== ""
            text: Presentation.chargeModeText(root.hoveredCharge || root.chargeMode,
              root.dellThresholdsReady ? root.effStart() : null, root.dellThresholdsReady ? root.effEnd() : null)
          }
        }

        // ---------- Power flow chain ----------
        // At its full size from the moment the panel opens, so nothing
        // below moves when the first reading lands (see flowChain).
        PanelSeparator {
          foreground: root.ink
          visible: root.flowShown
        }

        Column {
          id: flowSection
          objectName: "flowSection"
          width: parent.width
          spacing: Style.space(10)
          visible: root.flowShown

          // Adapter, "Other" and the totals are inferred, so the section
          // says so; while the helper measures it says that instead.
          SectionHeader {
            text: "POWER FLOW"
            hint: root.powerChain ? "Estimates" : "Measuring…"
          }

          Row {
            id: flowRow
            width: parent.width
            spacing: Style.space(4)

            readonly property real arrowWidth: Style.space(14)
            readonly property real nodeWidth: Math.floor((width - arrowWidth * 2 - spacing * 4) / 3)
            // The three tiles share one height (the battery's sub-line sets
            // it); only an open breakdown makes Components taller.
            readonly property real tileHeight: Math.max(sourceNode.baseHeight, componentsNode.baseHeight, batteryNode.baseHeight)

            // Source: always on the left. Shows the power provided by the
            // adapter (psys + battery charge).
            FlowNode {
              id: sourceNode
              objectName: "flowSource"
              width: flowRow.nodeWidth
              minHeight: flowRow.tileHeight
              held: root.flowHeld
              dimmed: root.flowOnBattery
              iconText: root.sourceIcon()
              title: root.flowChain && root.flowChain.source === "typec" ? "USB-C" : "AC"
              value: root.flowOnBattery ? "unplugged" : (root.flowChain ? root.plainWatt(root.flowChain.adapterW) : "—")
            }

            FlowArrow {
              dir: root.sourceFlowDir()
              height: flowRow.tileHeight
            }

            // Components: icon + total; the breakdown opens under the "+".
            FlowNode {
              id: componentsNode
              objectName: "flowComponents"
              width: flowRow.nodeWidth
              minHeight: flowRow.tileHeight
              held: root.flowHeld
              iconText: "\uf2db"
              title: "Components"
              value: root.flowChain ? root.plainWatt(root.flowChain.componentsW) : "—"
              collapsible: true
              rows: root.flowRows
            }

            FlowArrow {
              dir: root.batteryFlowDir()
              height: flowRow.tileHeight
            }

            // Battery: always on the right. + in, − out.
            FlowNode {
              id: batteryNode
              objectName: "flowBattery"
              width: flowRow.nodeWidth
              minHeight: flowRow.tileHeight
              held: root.flowHeld
              iconText: "\uf241"
              title: "Battery"
              value: root.flowChain ? root.signedWatt(root.flowChain.batteryW) : "—"
              sub: root.batterySubText()
              hasSub: true
            }
          }
        }

        // ---------- Everything else: one summary line each until opened ----------
        PanelSeparator { foreground: root.bar.foreground }

        Column {
          objectName: "moreList"
          width: parent.width
          spacing: 0

        // ---------- Battery history: the last 24 hours, on demand ----------
        // Omarchy's own chart, drawn from the tallies its battery service
        // saves. A look back rather than a reading of now, so its line
        // carries the day's totals and the chart opens below it.
        MoreRow {
          id: usageSection
          objectName: "historySection"
          title: "Battery History"
          summary: root.historySummary()
          visible: root.historyReady

          readonly property bool empty: root.usage.measured === 0
          readonly property int hoveredIndex: chartMouse.containsMouse
            ? Math.max(0, Math.min(23, Math.floor(chartMouse.mouseX / usageChart.slot))) : -1
          readonly property var hovered: hoveredIndex >= 0 ? root.usage.columns[hoveredIndex] : null

          Caption {
            visible: usageSection.empty
            text: "Nothing recorded in the last 24 hours."
          }

          // One column per hour, oldest first: the level as a bar (dimmed
          // where it is only the line between two readings) over a strip for
          // the part of the hour on external power.
          Item {
            id: usageChart
            objectName: "historyChart"
            visible: !usageSection.empty
            width: parent.width
            implicitHeight: levelHeight + Style.space(3) + stripHeight

            readonly property real slot: width / 24
            readonly property int levelHeight: Style.space(36)
            readonly property int stripHeight: Style.space(3)

            // Counted rather than listed: every read hands a new array, and a
            // listed model would rebuild all 24 columns each time.
            Repeater {
              model: 24

              Item {
                id: hourColumn
                required property int index
                readonly property var hour: root.usage.columns[index]

                x: Math.round(index * usageChart.slot)
                width: Math.round((index + 1) * usageChart.slot) - x - 1
                height: usageChart.implicitHeight

                Rectangle {
                  visible: usageSection.hoveredIndex === hourColumn.index
                  x: -1
                  y: -Style.space(2)
                  width: parent.width + 2
                  height: parent.height + Style.space(4)
                  radius: Style.space(2)
                  color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.14)
                }

                Rectangle {
                  visible: hourColumn.hour.level >= 0
                  width: parent.width
                  height: Math.max(1, Math.round(usageChart.levelHeight * hourColumn.hour.level / 100))
                  y: usageChart.levelHeight - height
                  radius: 1
                  color: root.bar.foreground
                  opacity: hourColumn.hour.measured ? 0.9 : 0.3
                }

                Rectangle {
                  y: usageChart.implicitHeight - height
                  width: parent.width
                  height: usageChart.stripHeight
                  color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.12)

                  Rectangle {
                    width: Math.round(parent.width * hourColumn.hour.plugged / 3600)
                    height: parent.height
                    color: Commons.Color.accent
                  }
                }
              }
            }

            // Hover only: clicks and drags stay with the panel's scrolling.
            MouseArea {
              id: chartMouse
              objectName: "historyMouse"
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.NoButton
            }

            // Follows the hovered hour: its time and how far the level moved.
            HoverTip {
              objectName: "historyTip"
              visible: usageSection.hovered !== null
              centerX: (usageSection.hoveredIndex + 0.5) * usageChart.slot
              text: usageSection.hovered
                ? Model.usageHourText(usageSection.hovered, Model.clockText(usageSection.hovered.start),
                  Model.clockText(usageSection.hovered.start + 3600))
                : ""
            }
          }
        }

        // ---------- Fans and temperatures ----------
        // Opt-in from Settings; the closed row still shows the hottest reading.
        MoreRow {
          objectName: "sensorSection"
          title: "Fans & Temperatures"
          summary: root.sensorSummary()
          visible: root.sensorsReady

          // Counted rather than listed: the status poll hands a new array every
          // few seconds, and a listed model would rebuild (and re-animate) every row.
          Repeater {
            model: root.fans.length
            FanRow {
              required property int index
              width: parent.width
              fan: root.fans[index] || null
              name: root.fanNames[index] || ""
              visible: !!(fan && fan.rpm !== null && fan.rpm !== undefined)
            }
          }

          Row {
            id: tempRow
            width: parent.width
            spacing: Style.space(6)
            visible: root.temps.length > 0

            Repeater {
              model: root.temps.length
              TempTile {
                required property int index
                width: (tempRow.width - tempRow.spacing * Math.max(0, root.temps.length - 1)) / Math.max(1, root.temps.length)
                reading: root.temps[index] || null
              }
            }
          }
        }

        MoreRow {
          objectName: "boostSection"
          title: "Fan Boost"
          summary: root.boostSummary()
          visible: root.fanBoostAvailable
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.fanBoostAvailable && (root.thermal === null || root.thermalModes.indexOf("custom") < 0 || root.thermal.profile === "custom")

            BoostSlider { group: "cpu"; title: "CPU fans boost" }
            BoostSlider { group: "gpu"; title: "GPU fans boost" }
          }

          Caption {
            visible: root.fanBoostAvailable && root.thermalModes.indexOf("custom") >= 0
              && root.thermal !== null && root.thermal.profile !== "custom"
            text: "Pick Custom above to set the fan boost."
          }
        }

        // ---------- USB ports: rarely changed, so summarised ----------
        MoreRow {
          objectName: "usbSection"
          title: "USB Ports"
          summary: root.usbSummary()
          visible: root.usbPowerShareReady || root.typeCPowerReady

          // An on/off setting reads best as a switch, as in the stock panel.
          Item {
            objectName: "usbPowerShareRow"
            width: parent.width
            visible: root.usbPowerShareReady
            implicitHeight: Math.max(powerShareLabel.implicitHeight, powerShareSwitch.implicitHeight)

            InfoLabel {
              id: powerShareLabel
              anchors.left: parent.left
              anchors.right: powerShareSwitch.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              text: "PowerShare: charge devices while off"
            }

            ToggleSwitch {
              id: powerShareSwitch
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              checked: root.dellStatus !== null && root.dellStatus.usbPowerShare === "Enabled"
              busy: root.dellBusy
              enabled: root.featureEnabled("usb")
              trackHeight: Math.round(powerShareLabel.font.pixelSize * 1.2)
              cursorPad: Style.space(3)
              foreground: root.bar.foreground
              onToggled: if (!root.dellBusy) root.setUsbPowerShare()
            }
          }

          Item {
            width: parent.width
            visible: root.typeCPowerReady
            implicitHeight: typeCChoices.implicitHeight

            InfoLabel {
              anchors.left: parent.left
              anchors.right: typeCChoices.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              text: "Type-C output"
            }

            Row {
              id: typeCChoices
              anchors.right: parent.right
              spacing: Style.space(6)

              Repeater {
                model: ["7.5W", "15W"]
                Button {
                  required property string modelData
                  width: Style.space(64)
                  text: modelData.replace("W", " W")
                  fontSize: Style.font.bodySmall
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  bordered: true
                  enabled: !root.dellBusy && root.featureEnabled("usb")
                  active: root.dellStatus !== null && root.dellStatus.typeCPower === modelData
                  tooltipText: "Most power the USB-C port gives connected devices"
                  onClicked: root.setDellTypeCPower(modelData)
                }
              }
            }
          }
        }

        MoreRow {
          objectName: "detailsSection"
          title: "Battery Details"
          summary: Presentation.detailsSummary(root.basicBattery)
          visible: root.featureShown("batteryDetails")
          InfoPair { label: "Firmware health"; value: Presentation.healthText(root.basicBattery) }
          InfoPair { label: "Capacity health"; value: Presentation.capacityHealthText(root.basicBattery) }
          InfoPair { label: "Full capacity"; value: Presentation.capacityText(root.basicBattery) }
          InfoPair { label: "Design capacity"; value: Presentation.designText(root.basicBattery) }
          InfoPair { label: "Temperature"; value: Presentation.numberText(root.basicBattery.temperatureC, "°C", 1) }
          Caption {
            visible: root.basicBattery.energyEstimated === true || Presentation.finite(root.basicBattery.capacityHealthPercent)
            text: "Estimate derived from charge readings"
          }
        }

        // Policy status stays visible here; configuring it happens in Settings.
        MoreRow {
          objectName: "policyRow"
          title: "Power Saving"
          summary: root.policySummary()
          navigates: true
          visible: root.policiesShown
          onActivated: root.featuresOpen = true
        }
        // Only a pause needs words: why the automatic changes are held back.
        Caption {
          objectName: "policyReason"
          visible: root.policiesShown && root.policiesPaused
          bottomPadding: Style.space(6)
          text: !root.powerController ? ""
            : (root.powerController.ownership.conflict || !root.powerController.ownership.known
              ? root.powerController.ownership.reason : root.powerController.policyReason)
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
        }

        MoreRow {
          objectName: "openSettings"
          title: "Settings"
          shortcut: "F"
          navigates: true
          onActivated: root.featuresOpen = true
        }
        }
        }
      }
      }

      // Thin position indicator, shown only when the content is taller than the panel.
      Rectangle {
        visible: panelScroll.scrollable
        anchors.right: parent.right
        width: Style.space(3)
        radius: width / 2
        y: panelScroll.height * panelScroll.visibleArea.yPosition
        height: Math.max(Style.space(24), panelScroll.height * panelScroll.visibleArea.heightRatio)
        color: root.bar.foreground
        opacity: panelScroll.moving ? 0.5 : 0.25
        Behavior on opacity { NumberAnimation { duration: Style.duration(150) } }
      }
    }
  }

  // A summary row in the panel's list, one open at a time.
  component MoreRow: Section {
    width: parent.width
    bar: root.bar
    bleed: root.rowBleed
    selfToggle: false
    expanded: !navigates && root.openSection !== "" && root.openSection === objectName
    onToggleRequested: root.openSection = root.openSection === objectName ? "" : objectName
  }

  // Section label with an optional muted status on the right ("Applying…",
  // "Off in settings") so pending and disabled states never move controls.
  component SectionHeader: Item {
    property string text: ""
    property string hint: ""
    width: parent.width
    implicitHeight: headerLabel.implicitHeight
    PanelSectionHeader {
      id: headerLabel
      text: parent.text
      foreground: root.ink
      fontFamily: root.inkFont
    }
    Text {
      anchors.right: parent.right
      anchors.baseline: headerLabel.baseline
      textFormat: Text.PlainText
      text: parent.hint
      color: root.ink
      opacity: 0.55
      font.family: root.inkFont
      font.pixelSize: Style.font.caption
    }
  }

  // A tooltip drawn inside the panel, styled like the threshold one (the
  // bar's own tooltips only anchor items in the bar window): above its
  // parent, centred on centerX and kept inside the parent's width.
  component HoverTip: Rectangle {
    id: tip
    property string text: ""
    property real centerX: 0
    z: 5
    y: -height - Style.space(4)
    x: Math.max(0, Math.min(parent.width - width, centerX - width / 2))
    width: Math.min(parent.width, tipLabel.implicitWidth + 14)
    height: tipLabel.implicitHeight + 8
    radius: Math.max(2, Style.cornerRadius)
    color: Commons.Color.tooltip.background
    border.width: 1
    border.color: Commons.Color.tooltip.border

    Text {
      id: tipLabel
      anchors.centerIn: parent
      width: Math.min(implicitWidth, tip.parent.width - 14)
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
      text: tip.text
      color: Commons.Color.tooltip.text
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  // Rows of equal choices where a short last row shares the full width, so
  // an odd count never leaves one chip orphaned beside an empty cell.
  component ChoiceFlow: Flow {
    property int columns: 2
    property int count: 0
    readonly property int lastRowStart: count - (count % columns === 0 ? columns : count % columns)
    width: parent.width
    spacing: Style.space(6)
    // Whole pixels keep the Flow from wrapping early; the last cell in each
    // row takes the remainder so every row ends flush.
    function cellWidth(i) {
      var n = i >= lastRowStart ? count - lastRowStart : columns
      var base = Math.floor((width - spacing * (n - 1)) / n)
      var col = i >= lastRowStart ? i - lastRowStart : i % columns
      return col === n - 1 ? width - (n - 1) * (base + spacing) : base
    }
  }

  component Caption: Text {
    width: parent.width
    elide: Text.ElideRight
    textFormat: Text.PlainText
    color: root.bar.foreground
    opacity: 0.6
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.caption
  }

  // One fan: its name, a bar of its speed against its maximum, and its rpm.
  component FanRow: Item {
    id: fanRow
    property var fan: null
    property string name: ""

    implicitHeight: Math.max(fanName.implicitHeight, fanRpm.implicitHeight)

    Text {
      id: fanName
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(84)
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: fanRow.name
      color: root.bar.foreground
      opacity: 0.6
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Rectangle {
      anchors.left: fanName.right
      anchors.leftMargin: Style.space(8)
      anchors.right: fanRpm.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      height: Style.space(4)
      radius: height / 2
      color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.12)

      Rectangle {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        height: parent.height
        radius: parent.radius
        width: parent.width * Model.fanFraction(fanRow.fan)
        color: root.bar.foreground

        Behavior on width { NumberAnimation { duration: Style.duration(400); easing.type: Easing.OutCubic } }
      }
    }

    Text {
      id: fanRpm
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(66)
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: fanRow.fan && fanRow.fan.rpm !== null ? fanRow.fan.rpm + " rpm" : "—"
      color: root.bar.foreground
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  // One temperature: the reading, and what it is of.
  component TempTile: Rectangle {
    id: tempTile
    property var reading: null

    implicitHeight: tempBox.implicitHeight + Style.space(10)
    radius: Math.max(2, Style.cornerRadius)
    color: "transparent"
    border.width: 1
    border.color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.3)

    Column {
      id: tempBox
      anchors.centerIn: parent
      spacing: Style.space(1)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: tempTile.reading ? tempTile.reading.c + "°" : "—"
        color: tempTile.reading && tempTile.reading.c >= 90 ? Commons.Color.urgent : root.bar.foreground
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: tempTile.reading ? tempTile.reading.label : ""
        color: root.bar.foreground
        opacity: 0.6
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
  }

  // The boost shared by a group of fans (cpu or gpu), in percent of the kernel's 0-255.
  component BoostSlider: Column {
    id: boostBox
    property string group: ""
    property string title: ""
    readonly property var boost: Model.groupBoost(root.controlFans, group)

    width: parent.width
    spacing: Style.space(4)
    visible: boost !== null

    InfoPair {
      label: boostBox.title
      value: (boostSlider.dragging ? Math.round(boostSlider.liveValue) : Model.boostPercent(boostBox.boost)) + "%"
    }

    PanelSlider {
      id: boostSlider
      width: parent.width
      bar: root.bar
      minimum: 0
      maximum: 100
      step: 5
      integer: true
      value: Model.boostPercent(boostBox.boost)
      enabled: !root.dellBusy && root.featureEnabled("fanBoost")
      onReleased: function(v) { root.setFanBoost(boostBox.group, v) }
    }
  }

  // A dotted run between two flow nodes. The lit dots march the way the
  // power goes, quicker the more watts flow; a chevron at the far end keeps
  // the direction readable with motion off. Idle, the run stays dim.
  // Three square pixels marching the way the power flows (pixel-art feel),
  // dim and still when nothing flows. With motion off they hold a ramp
  // that brightens toward the head, so the direction still reads.
  component FlowArrow: Item {
    id: flowArrow
    property string dir: "none"
    property int phase: 0

    width: parent.arrowWidth

    function dotOpacity(index) {
      if (dir === "none") return 0.22
      var idx = dir === "left" ? (2 - index) : index
      if (Style.reduceMotion) return [0.3, 0.6, 1.0][idx]
      return phase === idx ? 1.0 : 0.22
    }

    Timer {
      interval: 240
      running: root.opened && flowArrow.visible && flowArrow.dir !== "none" && !Style.reduceMotion
      repeat: true
      onTriggered: flowArrow.phase = (flowArrow.phase + 1) % 3
    }

    Row {
      anchors.centerIn: parent
      spacing: 2

      Repeater {
        model: 3
        Rectangle {
          required property int index
          width: 3
          height: 3
          color: root.ink
          opacity: flowArrow.dotOpacity(index)
        }
      }
    }
  }

  // One tile of the flow: icon, name, watts and, on the battery, a
  // sub-line with the pack voltage and current. While the panel waits for
  // the helper (held) the figures show the last reading, dimmed.
  component FlowNode: Item {
    id: node
    property string iconText: ""
    property string title: ""
    property string value: ""
    property string sub: ""
    // Keeps the sub-line's room while it is still empty.
    property bool hasSub: false
    property var rows: []
    property bool dimmed: false
    property bool held: false
    property bool collapsible: false
    property bool expanded: false
    property real minHeight: 0
    // Its height with the breakdown shut, which the row matches.
    readonly property real baseHeight: nodeHead.implicitHeight + Style.space(12)
    readonly property real figureOpacity: held ? 0.45 : 1

    implicitHeight: Math.max(minHeight, nodeBox.implicitHeight + Style.space(12))

    Rectangle {
      anchors.fill: parent
      radius: Math.max(2, Style.cornerRadius)
      color: "transparent"
      border.width: 1
      border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, node.dimmed ? 0.12 : 0.3)
    }

    // From the top, so the three tiles' lines sit level.
    Column {
      id: nodeBox
      anchors.top: parent.top
      anchors.topMargin: Style.space(6)
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width - Style.space(10)
      spacing: Style.space(2)

      Column {
        id: nodeHead
        width: parent.width
        spacing: Style.space(2)

        Text {
          textFormat: Text.PlainText
          visible: node.iconText !== ""
          text: node.iconText
          color: root.ink
          opacity: node.dimmed ? 0.4 : 1
          font.family: root.inkFont
          font.pixelSize: Style.font.title
          anchors.horizontalCenter: parent.horizontalCenter
        }

        Text {
          textFormat: Text.PlainText
          text: node.title
          color: root.ink
          opacity: node.dimmed ? 0.4 : 0.6
          font.family: root.inkFont
          font.pixelSize: Style.font.caption
          anchors.horizontalCenter: parent.horizontalCenter
          elide: Text.ElideRight
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
        }

        // Power line + small "+"/"−" square to open the breakdown.
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(6)

          Text {
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: node.value
            color: root.ink
            opacity: (node.dimmed ? 0.5 : 1) * node.figureOpacity
            font.family: root.inkFont
            font.pixelSize: Style.font.bodySmall
            font.bold: true
            Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
          }

          Rectangle {
            objectName: node.collapsible ? "flowBreakdownToggle" : ""
            visible: node.collapsible
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(16)
            height: Style.space(16)
            radius: 2
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, toggleMouse.containsMouse ? 0.7 : 0.4)
            signal clicked()
            onClicked: node.expanded = !node.expanded

            Text {
              textFormat: Text.PlainText
              text: node.expanded ? "\u2212" : "+"
              anchors.centerIn: parent
              color: root.ink
              font.family: root.inkFont
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: toggleMouse
              anchors.fill: parent
              anchors.margins: -Style.space(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: parent.clicked()
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: node.hasSub || node.sub !== ""
          text: node.sub
          color: root.ink
          opacity: 0.5 * node.figureOpacity
          font.family: root.inkFont
          // Slightly smaller than caption: the battery sub packs
          // "8.68 V · 1.84 A" into a third-width tile.
          font.pixelSize: Math.max(8, Style.font.caption - 1)
          anchors.horizontalCenter: parent.horizontalCenter
          elide: Text.ElideRight
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        }
      }

      // The breakdown: name on the left, watts on the right.
      Repeater {
        model: node.collapsible && !node.expanded ? [] : node.rows

        Item {
          required property var modelData
          width: parent.width
          implicitHeight: Math.max(rowLabel.implicitHeight, rowValue.implicitHeight)

          Text {
            id: rowLabel
            anchors.left: parent.left
            anchors.right: rowValue.left
            anchors.rightMargin: Style.space(4)
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: modelData.label
            color: root.ink
            opacity: 0.5
            font.family: root.inkFont
            // The sub-line's size: "CPU package 12.0 W" fits a third-width tile.
            font.pixelSize: Math.max(8, Style.font.caption - 1)
          }

          Text {
            id: rowValue
            anchors.right: parent.right
            textFormat: Text.PlainText
            text: modelData.value
            color: root.ink
            opacity: node.figureOpacity
            font.family: root.inkFont
            font.pixelSize: Math.max(8, Style.font.caption - 1)
            font.bold: true
          }
        }
      }
    }
  }

  component InfoPair: Row {
    property string label: ""
    property string value: ""

    width: parent.width
    spacing: Style.space(8)

    InfoLabel { text: label }
    Item { width: Math.max(0, parent.width - parent.children[0].implicitWidth - parent.children[2].implicitWidth - parent.spacing * 2); height: 1 }
    InfoValue { text: value }
  }

  component InfoLabel: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    opacity: 0.6
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  component InfoValue: Text {
    textFormat: Text.PlainText
    color: root.bar.foreground
    font.family: root.bar.fontFamily
    font.pixelSize: Style.font.bodySmall
  }
}
