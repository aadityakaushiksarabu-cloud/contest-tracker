import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "aaditya.contests"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // UI & runtime state (exposed cleanly for `omarchy agent look plugin --set`)
  property bool popupOpen: false
  property bool loading: false
  property string errorText: ""
  property string activeTab: "upcoming"
  property string activeFilter: "ALL"
  property string hostFilter: "all"
  property string timezone: "IST"
  property bool autoRefresh: true
  property int refreshMinutes: 30
  property bool remindersEnabled: true
  property var reminderLeadMinutes: [60, 15]
  property var reminderTags: []
  property bool tagDrawerOpen: false
  property var enabledPlatforms: ["CF", "AC", "CC", "LC"]
  property var userOverrides: ({})

  property var contestsByPlatform: ({ CF: [], AC: [], CC: [], LC: [] })
  property var contests: []
  property var registeredMap: ({})
  property var pendingConfirmContest: null
  property int nowSec: Math.floor(Date.now() / 1000)
  property int lastUpdatedSec: 0
  property int pendingFetches: 0
  property int failedFetches: 0
  property var mutedIds: ({})
  property var sentReminders: ({})
  property bool stateLoaded: false
  property bool skipStartupFetch: false
  property string statePath: (Quickshell.env("HOME") || "") + "/.local/state/omarchy/settings/aaditya-contests.json"

  readonly property bool opened: root.popupOpen

  // Apply user settings from shell.json when provided
  onSettingsChanged: applySettings()

  function applySettings() {
    var s = root.settings || {}
    var ov = root.userOverrides || {}
    if (!ov.timezone && s.timezone !== undefined) root.timezone = Model.safeTimezone(s.timezone)
    if (!ov.autoRefresh && typeof s.autoRefresh === "boolean") root.autoRefresh = s.autoRefresh
    if (s.refreshMinutes !== undefined) {
      var rm = Math.floor(Number(s.refreshMinutes))
      root.refreshMinutes = isFinite(rm) ? Math.max(10, Math.min(360, rm)) : 30
    }
    if (!ov.remindersEnabled && typeof s.remindersEnabled === "boolean") root.remindersEnabled = s.remindersEnabled
    if (Array.isArray(s.reminderLeadMinutes)) {
      root.reminderLeadMinutes = Model.normalizeLeadMinutes(s.reminderLeadMinutes)
    }
    if (!ov.reminderTags && Array.isArray(s.reminderTags)) {
      root.reminderTags = Model.normalizeReminderTags(s.reminderTags)
    }
    if (!ov.hostFilter && s.hostFilter !== undefined) {
      root.hostFilter = Model.safeHostFilter(s.hostFilter)
    }
    if (Array.isArray(s.platforms) && s.platforms.length > 0) {
      var valid = []
      for (var i = 0; i < s.platforms.length; i++) {
        var p = String(s.platforms[i]).toUpperCase()
        if (Model.PLATFORM_ORDER.indexOf(p) !== -1 && valid.indexOf(p) === -1) valid.push(p)
      }
      if (valid.length > 0) root.enabledPlatforms = valid
    }
  }

  function open() {
    root.nowSec = Math.floor(Date.now() / 1000)
    root.popupOpen = true
    if (root.contests.length === 0 && !root.loading) {
      root.refresh()
    } else if (root.lastUpdatedSec > 0 && (root.nowSec - root.lastUpdatedSec) > 300 && !root.loading) {
      root.refresh()
    }
  }

  function close() {
    root.popupOpen = false
  }

  function toggle() {
    if (root.popupOpen) root.close()
    else root.open()
  }

  function loadPersistedState(rawText) {
    if (!rawText || typeof rawText !== "string" || rawText.length > Model.MAX_STATE_BYTES) return
    var parsed
    try { parsed = JSON.parse(rawText) } catch (e) { return }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return

    var ov = {}
    if (typeof parsed.timezone === "string") {
      root.timezone = Model.safeTimezone(parsed.timezone)
      ov.timezone = true
    }
    if (typeof parsed.activeTab === "string") {
      root.activeTab = parsed.activeTab === "registered" ? "registered" : "upcoming"
      ov.activeTab = true
    }
    if (parsed.registeredMap && typeof parsed.registeredMap === "object" && !Array.isArray(parsed.registeredMap)) {
      root.registeredMap = Model.syncRegistered(parsed.registeredMap, root.contests, Math.floor(Date.now() / 1000))
    }
    if (typeof parsed.autoRefresh === "boolean") {
      root.autoRefresh = parsed.autoRefresh
      ov.autoRefresh = true
    }
    if (typeof parsed.remindersEnabled === "boolean") {
      root.remindersEnabled = parsed.remindersEnabled
      ov.remindersEnabled = true
    }
    if (typeof parsed.hostFilter === "string") {
      root.hostFilter = Model.safeHostFilter(parsed.hostFilter)
      ov.hostFilter = true
    }
    if (Array.isArray(parsed.reminderTags)) {
      root.reminderTags = Model.normalizeReminderTags(parsed.reminderTags)
      ov.reminderTags = true
    }
    root.userOverrides = ov

    var muted = {}
    if (parsed.mutedIds && typeof parsed.mutedIds === "object" && !Array.isArray(parsed.mutedIds)) {
      var mk = Object.keys(parsed.mutedIds)
      for (var i = 0; i < mk.length && i < 100; i++) {
        var key = Model.safeId(mk[i], 80)
        if (key && parsed.mutedIds[mk[i]] === true) muted[key] = true
      }
    }
    root.mutedIds = muted

    var sent = {}
    var cutoff = Math.floor(Date.now() / 1000) - 86400 * 3
    if (parsed.sentReminders && typeof parsed.sentReminders === "object" && !Array.isArray(parsed.sentReminders)) {
      var sk = Object.keys(parsed.sentReminders)
      for (var j = 0; j < sk.length && j < 200; j++) {
        var rkey = Model.safeId(sk[j], 96)
        var ts = Number(parsed.sentReminders[sk[j]])
        if (rkey && isFinite(ts) && ts >= cutoff) sent[rkey] = ts
      }
    }
    root.sentReminders = sent
  }

  function savePersistedState() {
    if (!root.statePath) return
    var now = Math.floor(Date.now() / 1000)
    var cutoff = now - 86400 * 3
    var prunedSent = {}
    var sentKeys = Object.keys(root.sentReminders || {})
    for (var s = 0; s < sentKeys.length && s < 200; s++) {
      var sk = Model.safeId(sentKeys[s], 96)
      var ts = Number(root.sentReminders[sentKeys[s]])
      if (sk && isFinite(ts) && ts >= cutoff) prunedSent[sk] = ts
    }
    var prunedMuted = {}
    var mutedKeys = Object.keys(root.mutedIds || {})
    for (var m = 0; m < mutedKeys.length && m < 100; m++) {
      var mk = Model.safeId(mutedKeys[m], 80)
      if (mk && root.mutedIds[mutedKeys[m]] === true) prunedMuted[mk] = true
    }
    var syncedReg = Model.syncRegistered(root.registeredMap, root.contests, now)
    var payload = {
      activeTab: root.activeTab,
      timezone: root.timezone,
      autoRefresh: root.autoRefresh,
      remindersEnabled: root.remindersEnabled,
      hostFilter: root.hostFilter,
      reminderTags: root.reminderTags,
      registeredMap: syncedReg,
      mutedIds: prunedMuted,
      sentReminders: prunedSent
    }
    var serialized = JSON.stringify(payload, null, 2)
    if (serialized.length > Model.MAX_STATE_BYTES) return
    stateFile.setText(serialized)
  }

  function markOverride(key) {
    var ov = Object.assign({}, root.userOverrides)
    ov[key] = true
    root.userOverrides = ov
  }

  function openUrl(rawUrl, contestForPrompt) {
    var safe = Model.safeContestUrl(rawUrl)
    if (!safe) return
    Quickshell.execDetached(["xdg-open", safe])
    if (contestForPrompt && contestForPrompt.id && !root.registeredMap[contestForPrompt.id]) {
      root.pendingConfirmContest = contestForPrompt
    }
  }

  function setActiveTab(tab) {
    root.activeTab = tab === "registered" ? "registered" : "upcoming"
    root.savePersistedState()
  }

  function toggleRegistered(contest) {
    if (!contest || !contest.id) return
    var id = Model.safeId(contest.id, 80)
    if (!id) return
    var reg = Object.assign({}, root.registeredMap)
    var sent = Object.assign({}, root.sentReminders)
    if (reg[id]) {
      delete reg[id]
      delete sent["reg:" + id + "@30"]
      delete sent["reg:" + id + "@5"]
    } else {
      var safeUrl = Model.safeContestUrl(contest.url)
      if (!safeUrl) return
      reg[id] = {
        id: id,
        platform: Model.cleanDisplayText(contest.platform, 8),
        platformName: Model.cleanDisplayText(contest.platformName || Model.PLATFORM_NAMES[contest.platform] || contest.platform, 24),
        name: Model.cleanDisplayText(contest.name, 140),
        category: Model.cleanDisplayText(contest.category, 32),
        hostType: contest.hostType === "official" ? "official" : "external",
        isOfficial: contest.hostType === "official",
        tags: Model.normalizeReminderTags(contest.tags),
        startSec: Math.floor(Number(contest.startSec)),
        durationSec: Math.floor(Number(contest.durationSec)),
        endSec: Math.floor(Number(contest.endSec)),
        url: safeUrl,
        isLive: contest.startSec <= root.nowSec && contest.endSec > root.nowSec,
        registeredAt: root.nowSec
      }
    }
    root.registeredMap = reg
    root.sentReminders = sent
    if (root.pendingConfirmContest && root.pendingConfirmContest.id === id) {
      root.pendingConfirmContest = null
    }
    root.savePersistedState()
    root.checkReminders()
  }

  function cycleTimezone() {
    root.timezone = Model.nextTimezone(root.timezone)
    root.markOverride("timezone")
    root.savePersistedState()
  }

  function setHostFilter(mode) {
    root.hostFilter = Model.safeHostFilter(mode)
    root.markOverride("hostFilter")
    root.savePersistedState()
  }

  function toggleAutoRefresh() {
    root.autoRefresh = !root.autoRefresh
    root.markOverride("autoRefresh")
    root.savePersistedState()
  }

  function toggleRemindersEnabled() {
    root.remindersEnabled = !root.remindersEnabled
    root.markOverride("remindersEnabled")
    root.savePersistedState()
  }

  function toggleReminderTag(tag) {
    var cur = Array.isArray(root.reminderTags) ? root.reminderTags.slice() : []
    var idx = cur.indexOf(tag)
    if (idx !== -1) cur.splice(idx, 1)
    else cur.push(tag)
    root.reminderTags = Model.normalizeReminderTags(cur)
    root.markOverride("reminderTags")
    root.savePersistedState()
  }

  function clearReminderTags() {
    root.reminderTags = []
    root.markOverride("reminderTags")
    root.savePersistedState()
  }

  function toggleContestMute(contestId) {
    var id = Model.safeId(contestId, 80)
    if (!id) return
    var copy = Object.assign({}, root.mutedIds)
    if (copy[id]) delete copy[id]
    else copy[id] = true
    root.mutedIds = copy
    root.savePersistedState()
  }

  function rebuildContests() {
    root.contests = Model.mergeContests(root.contestsByPlatform, root.nowSec, root.enabledPlatforms)
    root.registeredMap = Model.syncRegistered(root.registeredMap, root.contests, root.nowSec)
    root.checkReminders()
  }

  function sendReminderNotification(headline, body, actionLabel, safeUrl, urgency) {
    Quickshell.execDetached([
      "omarchy-notification-send",
      "--app-name", "CP Contests",
      "-g", "󰔸",
      "-u", urgency,
      headline,
      body,
      "--action", actionLabel, "xdg-open", "--with", safeUrl
    ])
  }

  function checkReminders() {
    var updatedSent = Object.assign({}, root.sentReminders)
    var sentChanged = false

    // 1. Exact 30 min & 5 min reminders for registered contests (always fire, ignore tag filter)
    var regDue = Model.findDueRegisteredReminders(root.registeredMap, root.nowSec, updatedSent)
    for (var r = 0; r < regDue.length && r < 3; r++) {
      var ri = regDue[r]
      var rc = ri.contest
      var rUrl = Model.safeContestUrl(rc.url)
      if (!rUrl) continue
      updatedSent[ri.key] = root.nowSec
      sentChanged = true

      var rPlat = Model.neutralizeMarkup(rc.platformName, 24)
      var rCat = Model.neutralizeMarkup(rc.category, 32)
      var rName = Model.neutralizeMarkup(rc.name, 120)
      var rStart = Model.neutralizeMarkup(Model.formatStartTime(rc.startSec, root.timezone), 48)
      var rHead = ri.leadMin <= 5
        ? strings.t("notify.reg.headline.5")
        : strings.t("notify.reg.headline").arg(Commons.I18n.formatNumber(ri.leadMin))
      var rBody = strings.t("notify.reg.body").arg(rPlat).arg(rCat).arg(rName).arg(rStart)
      root.sendReminderNotification(rHead, rBody, strings.t("notify.action.open"), rUrl, ri.leadMin <= 5 ? "critical" : "normal")
    }

    // 2. General tag-filtered reminders for non-registered contests
    if (root.remindersEnabled && root.contests.length > 0) {
      var due = Model.findDueReminders(
        root.contests,
        root.nowSec,
        root.reminderLeadMinutes,
        updatedSent,
        root.mutedIds,
        root.reminderTags,
        root.registeredMap
      )
      for (var i = 0; i < due.length && i < 3; i++) {
        var item = due[i]
        var c = item.contest
        var safeUrl = Model.safeContestUrl(c.url)
        if (!safeUrl) continue
        updatedSent[item.key] = root.nowSec
        sentChanged = true

        var safePlat = Model.neutralizeMarkup(c.platformName, 24)
        var safeCat = Model.neutralizeMarkup(c.category, 32)
        var safeName = Model.neutralizeMarkup(c.name, 120)
        var startLabel = Model.neutralizeMarkup(Model.formatStartTime(c.startSec, root.timezone), 48)
        var isNow = item.leadMin === 0

        var headline = isNow
          ? strings.t("notify.headline.live").arg(safePlat).arg(safeCat)
          : strings.t("notify.headline.soon").arg(safePlat).arg(safeCat).arg(Model.formatCountdown(item.diffSec, false))
        var body = isNow
          ? strings.t("notify.body.live").arg(safeName)
          : strings.t("notify.body").arg(safeName).arg(startLabel)
        var actionLabel = isNow ? strings.t("notify.action.open") : strings.t("notify.action.register")
        var urgency = (isNow || item.leadMin <= 15) ? "normal" : "low"
        root.sendReminderNotification(headline, body, actionLabel, safeUrl, urgency)
      }
    }

    if (sentChanged) {
      root.sentReminders = updatedSent
      root.savePersistedState()
    }
  }

  function refresh() {
    if (root.loading) return
    root.nowSec = Math.floor(Date.now() / 1000)
    root.failedFetches = 0
    root.errorText = ""

    var wants = {}
    for (var i = 0; i < root.enabledPlatforms.length; i++) {
      wants[root.enabledPlatforms[i]] = true
    }

    var count = 0
    if (wants.CF) { count++; cfProc.running = false; cfProc.running = true }
    if (wants.AC) { count++; acProc.running = false; acProc.running = true }
    if (wants.CC) { count++; ccProc.running = false; ccProc.running = true }
    if (wants.LC) { count++; lcProc.running = false; lcProc.running = true }

    if (count === 0) {
      root.loading = false
      return
    }
    root.pendingFetches = count
    root.loading = true
  }

  function finishFetch(platform, parsedList, ok) {
    if (ok) {
      var copy = Object.assign({}, root.contestsByPlatform)
      copy[platform] = parsedList
      root.contestsByPlatform = copy
      root.lastUpdatedSec = Math.floor(Date.now() / 1000)
    } else {
      root.failedFetches += 1
    }

    root.pendingFetches = Math.max(0, root.pendingFetches - 1)
    if (root.pendingFetches === 0) {
      root.loading = false
      root.errorText = root.failedFetches > 0 ? strings.t("status.error") : ""
      root.rebuildContests()
    }
  }

  readonly property var registeredList: {
    var map = root.registeredMap || {}
    var keys = Object.keys(map)
    var out = []
    for (var i = 0; i < keys.length; i++) {
      var c = map[keys[i]]
      if (c && c.endSec > root.nowSec - 21600) out.push(c)
    }
    out.sort(function(a, b) {
      var aLive = a.startSec <= root.nowSec && a.endSec > root.nowSec
      var bLive = b.startSec <= root.nowSec && b.endSec > root.nowSec
      if (aLive !== bLive) return aLive ? -1 : 1
      return a.startSec - b.startSec
    })
    return out
  }

  readonly property var nextSoonRegistered: {
    var list = root.registeredList
    for (var i = 0; i < list.length; i++) {
      var c = list[i]
      if (c.endSec > root.nowSec && (c.startSec - root.nowSec) <= 86400) return c
    }
    return null
  }

  // Prefer the soonest registered contest within 24h (or short live <= 6h), otherwise
  // the soonest short live contest or upcoming contest.
  readonly property var nextBarContest: {
    if (root.nextSoonRegistered) return root.nextSoonRegistered
    var list = root.contests
    if (!Array.isArray(list) || list.length === 0) return null
    var shortLive = null
    var firstUpcoming = null
    for (var i = 0; i < list.length; i++) {
      var c = list[i]
      if (!c) continue
      if (c.isLive || (c.startSec <= root.nowSec && c.endSec > root.nowSec)) {
        if (!shortLive && c.durationSec <= 21600) shortLive = c
      } else if (!firstUpcoming && c.startSec > root.nowSec) {
        firstUpcoming = c
      }
    }
    return shortLive || firstUpcoming || list[0]
  }

  readonly property bool nextIsShortLive: {
    var c = root.nextBarContest
    if (!c) return false
    var liveNow = c.isLive || (c.startSec <= root.nowSec && c.endSec > root.nowSec)
    return liveNow && c.durationSec <= 21600
  }

  readonly property bool nextIsSoon: {
    var c = root.nextBarContest
    if (!c || root.nextIsShortLive) return false
    var diff = c.startSec - root.nowSec
    return diff > 0 && diff <= 3600
  }

  readonly property string barLabel: {
    var c = root.nextBarContest
    if (!c) return "󰔸 " + strings.t("bar.none")
    if (root.nextIsShortLive) return "󰔸 " + strings.t("bar.live")
    var diff = c.startSec - root.nowSec
    if (diff <= 0) return "󰔸 " + strings.t("bar.live")
    return "󰔸 " + Model.formatCountdown(diff, false)
  }

  readonly property string barTooltip: {
    var c = root.nextBarContest
    if (!c) return root.loading ? strings.t("tooltip.loading") : strings.t("tooltip.empty")
    var plat = Model.neutralizeMarkup(c.platformName, 24)
    var cat = Model.neutralizeMarkup(c.category, 32)
    var name = Model.neutralizeMarkup(c.name, 100)
    var header = strings.t("tooltip.line").arg(plat).arg(cat)
    var liveNow = c.startSec <= root.nowSec && c.endSec > root.nowSec
    var timing = liveNow
      ? strings.t("tooltip.live").arg(Model.formatCountdown(c.endSec - root.nowSec, false))
      : strings.t("tooltip.when").arg(
          Model.neutralizeMarkup(Model.formatStartTime(c.startSec, root.timezone), 48)
        ).arg(Model.formatCountdown(c.startSec - root.nowSec, false))
    return header + "\n" + name + "\n" + timing + "\n" + strings.t("tooltip.hint")
  }

  readonly property var platformFilteredContests: {
    var f = root.activeFilter
    var list = root.contests
    if (!Array.isArray(list)) return []
    if (f === "ALL") return list
    var out = []
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].platform === f) out.push(list[i])
    }
    return out
  }

  readonly property var filteredContests: {
    var base = root.platformFilteredContests
    var hf = root.hostFilter
    if (hf === "all") return base
    var wantOfficial = hf === "official"
    var out = []
    for (var i = 0; i < base.length; i++) {
      var isOff = base[i] && base[i].hostType === "official"
      if (isOff === wantOfficial) out.push(base[i])
    }
    return out
  }

  // Segregated display list: when viewing "all" and both official and external exist,
  // group under "Hosted by site" and "External / sponsored" section headers.
  readonly property var displayItems: {
    var list = root.filteredContests
    if (!Array.isArray(list) || list.length === 0) return []
    if (root.hostFilter !== "all") {
      var flat = []
      for (var k = 0; k < list.length; k++) flat.push({ kind: "contest", contest: list[k] })
      return flat
    }
    var official = []
    var external = []
    for (var i = 0; i < list.length; i++) {
      var c = list[i]
      if (!c) continue
      if (c.hostType === "official") official.push(c)
      else external.push(c)
    }
    var items = []
    if (official.length > 0 && external.length > 0) {
      items.push({ kind: "header", label: strings.t("section.official"), count: official.length, official: true })
      for (var o = 0; o < official.length; o++) items.push({ kind: "contest", contest: official[o] })
      items.push({ kind: "header", label: strings.t("section.external"), count: external.length, official: false })
      for (var e = 0; e < external.length; e++) items.push({ kind: "contest", contest: external[e] })
    } else {
      for (var j = 0; j < list.length; j++) items.push({ kind: "contest", contest: list[j] })
    }
    return items
  }

  function countForHost(mode) {
    var list = root.platformFilteredContests
    if (!Array.isArray(list)) return 0
    if (mode === "all") return list.length
    var wantOfficial = mode === "official"
    var n = 0
    for (var i = 0; i < list.length; i++) {
      var isOff = list[i] && list[i].hostType === "official"
      if (isOff === wantOfficial) n++
    }
    return n
  }

  function countForPlatform(code) {
    var list = root.contests
    if (!Array.isArray(list)) return 0
    if (code === "ALL") return list.length
    var n = 0
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].platform === code) n++
    }
    return n
  }

  function platformAccentColor(platform) {
    // Harmonized subtle semantic tints that stay legible on both dark and light themes.
    if (platform === "CF") return "#5ea1ff"
    if (platform === "AC") return "#6bd49c"
    if (platform === "CC") return "#e6a86a"
    if (platform === "LC") return "#f2c14e"
    return Commons.Color.accent
  }

  function countdownLabel(c) {
    if (!c) return ""
    var liveNow = c.startSec <= root.nowSec && c.endSec > root.nowSec
    if (liveNow) return strings.t("countdown.left").arg(Model.formatCountdown(c.endSec - root.nowSec, root.popupOpen))
    return Model.formatCountdown(c.startSec - root.nowSec, root.popupOpen)
  }

  function tzBadgeLabel() {
    if (root.timezone === "IST") return "IST"
    if (root.timezone === "UTC") return "UTC"
    return "Local"
  }

  Component.onCompleted: {
    applySettings()
    if (root.statePath) stateReadProc.running = true
  }

  Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // Bounded read of persisted state (at most MAX_STATE_BYTES + 1 byte ever enters memory).
  // Oversized or malformed state files are ignored safely instead of stalling startup.
  Process {
    id: stateReadProc
    command: ["head", "-c", String(Model.MAX_STATE_BYTES + 1), "--", root.statePath]
    stdout: StdioCollector {
      id: stateReadOut
      waitForEnd: true
    }
    onExited: function(exitCode) {
      if (exitCode === 0 && !root.stateLoaded) {
        var raw = stateReadOut.text || ""
        if (raw.length > 0 && raw.length <= Model.MAX_STATE_BYTES) {
          root.loadPersistedState(raw)
          root.applySettings()
        }
      }
      root.stateLoaded = true
    }
  }

  // Writer handle only (preload disabled so startup never loads an unbounded file).
  FileView {
    id: stateFile
    path: root.statePath
    preload: false
    printErrors: false
  }

  // Delay initial network fetch slightly so shell startup stays crisp.
  Timer {
    id: startupTimer
    interval: 1500
    running: !root.skipStartupFetch
    repeat: false
    onTriggered: root.refresh()
  }

  // Tick every 1s while popup is open for live countdowns, every 15s when closed
  // so registered 30m & 5m reminders fire promptly.
  Timer {
    id: tickTimer
    interval: root.popupOpen ? 1000 : 15000
    running: true
    repeat: true
    onTriggered: {
      root.nowSec = Math.floor(Date.now() / 1000)
      if (root.contests.length > 0 || root.registeredList.length > 0) root.checkReminders()
    }
  }

  // Periodic background refresh (user toggleable from footer and shell.json).
  Timer {
    id: refreshTimer
    interval: Math.max(10, root.refreshMinutes) * 60 * 1000
    running: root.autoRefresh
    repeat: true
    onTriggered: root.refresh()
  }

  // Network fetchers (fixed HTTPS endpoints, explicit argv, TLS >= 1.2, strict timeouts & size caps).
  Process {
    id: cfProc
    command: [
      "curl", "-fsSL",
      "--proto", "=https", "--tlsv1.2",
      "--connect-timeout", "8",
      "--max-time", "12",
      "--max-filesize", "2097152",
      "-A", "omarchy-contests/1.0",
      Model.ENDPOINTS.CF
    ]
    stdout: StdioCollector {
      id: cfOut
      waitForEnd: true
    }
    onExited: function(exitCode) {
      var list = exitCode === 0 ? Model.parseCodeforces(cfOut.text, Math.floor(Date.now() / 1000)) : []
      root.finishFetch("CF", list, exitCode === 0)
    }
  }

  Process {
    id: acProc
    command: [
      "curl", "-fsSL",
      "--proto", "=https", "--tlsv1.2",
      "--connect-timeout", "8",
      "--max-time", "12",
      "--max-filesize", String(Model.MAX_ATCODER_BYTES),
      "-A", "omarchy-contests/1.0",
      Model.ENDPOINTS.AC
    ]
    stdout: StdioCollector {
      id: acOut
      waitForEnd: true
    }
    onExited: function(exitCode) {
      var list = exitCode === 0 ? Model.parseAtCoder(acOut.text, Math.floor(Date.now() / 1000)) : []
      root.finishFetch("AC", list, exitCode === 0)
    }
  }

  Process {
    id: ccProc
    command: [
      "curl", "-fsSL",
      "--proto", "=https", "--tlsv1.2",
      "--connect-timeout", "8",
      "--max-time", "12",
      "--max-filesize", "2097152",
      "-A", "omarchy-contests/1.0",
      Model.ENDPOINTS.CC
    ]
    stdout: StdioCollector {
      id: ccOut
      waitForEnd: true
    }
    onExited: function(exitCode) {
      var list = exitCode === 0 ? Model.parseCodeChef(ccOut.text, Math.floor(Date.now() / 1000)) : []
      root.finishFetch("CC", list, exitCode === 0)
    }
  }

  Process {
    id: lcProc
    command: [
      "curl", "-fsSL",
      "--proto", "=https", "--tlsv1.2",
      "--connect-timeout", "8",
      "--max-time", "12",
      "--max-filesize", "1048576",
      "-A", "omarchy-contests/1.0",
      "-H", "Content-Type: application/json",
      "-X", "POST",
      "--data", Model.LEETCODE_QUERY,
      Model.ENDPOINTS.LC
    ]
    stdout: StdioCollector {
      id: lcOut
      waitForEnd: true
    }
    onExited: function(exitCode) {
      var list = exitCode === 0 ? Model.parseLeetCode(lcOut.text, Math.floor(Date.now() / 1000)) : []
      root.finishFetch("LC", list, exitCode === 0)
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barLabel
    active: root.nextIsShortLive || root.nextIsSoon
    tooltipText: root.barTooltip
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        if (root.nextBarContest) root.openUrl(root.nextBarContest.url)
      } else if (mouseButton === Qt.MiddleButton) {
        root.refresh()
      } else {
        root.toggle()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(444))
    contentHeight: popup.fittedContentHeight(contentColumn.implicitHeight, Style.space(640))

    Column {
      id: contentColumn
      width: parent.width
      spacing: Style.space(10)

      // Header row
      Item {
        id: headerRow
        width: parent.width
        height: Math.max(titleGroup.implicitHeight, headerActions.implicitHeight, Style.space(32))

        Row {
          id: titleGroup
          anchors.left: parent.left
          anchors.right: headerActions.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(8)

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰔸"
            color: Commons.Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.title
          }

          Column {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(40, parent.width - Style.space(30))
            spacing: Style.space(1)

            PlainText {
              text: strings.t("title")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.subtitle
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            PlainText {
              text: strings.tn("status.count", root.filteredContests.length)
                .arg(Commons.I18n.formatNumber(root.filteredContests.length))
              color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.65)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
              width: parent.width
            }
          }
        }

        Row {
          id: headerActions
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          // Timezone toggle chip (IST / Local / UTC)
          BorderSurface {
            id: tzChip
            anchors.verticalCenter: parent.verticalCenter
            width: tzLabel.implicitWidth + Style.space(14)
            height: Style.space(24)
            radius: Style.cornerRadius
            color: tzMouse.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.14)
            borderSpec: Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)

            PlainText {
              id: tzLabel
              anchors.centerIn: parent
              text: "󰅐 " + root.tzBadgeLabel()
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: tzMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.cycleTimezone()
            }
          }

          PanelActionButton {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰑐"
            foreground: Commons.Color.popups.text
            tooltipText: strings.t("action.refresh")
            enabled: !root.loading
            onClicked: root.refresh()
          }

          PanelActionButton {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅖"
            foreground: Commons.Color.popups.text
            tooltipText: strings.t("action.close")
            onClicked: root.close()
          }
        }
      }

      // Primary tabs: Upcoming vs Registered
      Row {
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: [
            { tab: "upcoming", labelKey: "tab.upcoming", count: root.contests.length },
            { tab: "registered", labelKey: "tab.registered", count: root.registeredList.length }
          ]

          delegate: BorderSurface {
            id: mainTabBtn
            required property var modelData
            readonly property bool selected: root.activeTab === modelData.tab

            width: (parent.width - Style.space(6)) / 2
            height: Style.space(28)
            radius: Style.cornerRadius
            color: selected
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
              : (tabMouse.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.05))
            borderSpec: selected
              ? Border.controlSpec("hover-cursor", Commons.Color.accent, Commons.Color.accent)
              : Border.controlSpec("normal", Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.12), Commons.Color.accent)

            PlainText {
              anchors.centerIn: parent
              text: strings.t(mainTabBtn.modelData.labelKey) + "  " + Commons.I18n.formatNumber(mainTabBtn.modelData.count)
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: mainTabBtn.selected
            }

            MouseArea {
              id: tabMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setActiveTab(mainTabBtn.modelData.tab)
            }
          }
        }
      }

      // Prompt banner right after clicking Register on an untracked contest
      BorderSurface {
        visible: !!root.pendingConfirmContest && !root.registeredMap[root.pendingConfirmContest.id]
        width: parent.width
        height: Style.space(32)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.14)
        borderSpec: Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)

        Item {
          anchors.fill: parent
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(8)

          PlainText {
            anchors.left: parent.left
            anchors.right: promptActions.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            text: root.pendingConfirmContest
              ? strings.t("reg.prompt").arg(root.pendingConfirmContest.name)
              : ""
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 1
            elide: Text.ElideRight
          }

          Row {
            id: promptActions
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            BorderSurface {
              width: promptYes.implicitWidth + Style.space(10)
              height: Style.space(20)
              radius: Style.cornerRadius
              color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
              borderSpec: Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)

              PlainText {
                id: promptYes
                anchors.centerIn: parent
                text: strings.t("reg.track")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 2
                font.bold: true
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleRegistered(root.pendingConfirmContest)
              }
            }

            BorderSurface {
              width: Style.space(20)
              height: Style.space(20)
              radius: Style.cornerRadius
              color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08)
              borderSpec: Border.none()

              PlainText {
                anchors.centerIn: parent
                text: "󰅖"
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 2
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.pendingConfirmContest = null
              }
            }
          }
        }
      }

      // Pinned "next registered" banner inside Upcoming view
      BorderSurface {
        visible: root.activeTab === "upcoming" && !!root.nextSoonRegistered
        width: parent.width
        height: Style.space(28)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.1)
        borderSpec: Border.controlSpec("normal", Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35), Commons.Color.accent)

        Item {
          anchors.fill: parent
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(8)

          PlainText {
            anchors.left: parent.left
            anchors.right: nextRegViewBtn.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            text: {
              var nr = root.nextSoonRegistered
              if (!nr) return ""
              var isL = nr.startSec <= root.nowSec
              var timing = isL ? strings.t("badge.live") : ("in " + Model.formatCountdown(nr.startSec - root.nowSec, false))
              return strings.t("reg.banner").arg(nr.platform).arg(nr.category).arg(timing)
            }
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 1
            elide: Text.ElideRight
          }

          BorderSurface {
            id: nextRegViewBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: nextRegViewLbl.implicitWidth + Style.space(10)
            height: Style.space(18)
            radius: Style.cornerRadius
            color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
            borderSpec: Border.none()

            PlainText {
              id: nextRegViewLbl
              anchors.centerIn: parent
              text: strings.t("reg.banner.view")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption - 2
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setActiveTab("registered")
            }
          }
        }
      }

      // Platform filter tabs
      Flow {
        visible: root.activeTab === "upcoming"
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: ["ALL", "CF", "AC", "CC", "LC"]

          delegate: BorderSurface {
            id: filterChip
            required property string modelData
            readonly property bool selected: root.activeFilter === modelData
            readonly property int count: root.countForPlatform(modelData)
            readonly property string label: modelData === "ALL" ? strings.t("filter.all") : modelData

            width: chipText.implicitWidth + Style.space(16)
            height: Style.space(24)
            radius: Style.cornerRadius
            color: selected
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
              : (chipMouse.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.06))
            borderSpec: selected
              ? Border.controlSpec("hover-cursor", Commons.Color.accent, Commons.Color.accent)
              : Border.none()

            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            PlainText {
              id: chipText
              anchors.centerIn: parent
              text: filterChip.label + " " + Commons.I18n.formatNumber(filterChip.count)
              color: filterChip.selected
                ? Commons.Color.popups.text
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.78)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: filterChip.selected
            }

            MouseArea {
              id: chipMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.activeFilter = filterChip.modelData
            }
          }
        }
      }

      // Host segregation tabs (All / Official site-hosted / External & sponsored)
      Row {
        visible: root.activeTab === "upcoming"
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: [
            { mode: "all", labelKey: "filter.all" },
            { mode: "official", labelKey: "filter.official" },
            { mode: "external", labelKey: "filter.external" }
          ]

          delegate: BorderSurface {
            id: hostChip
            required property var modelData
            readonly property bool selected: root.hostFilter === modelData.mode
            readonly property int count: root.countForHost(modelData.mode)

            width: hostChipText.implicitWidth + Style.space(14)
            height: Style.space(22)
            radius: Style.cornerRadius
            color: selected
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
              : (hostMouse.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.04))
            borderSpec: selected
              ? Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)
              : Border.controlSpec("normal", Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.1), Commons.Color.accent)

            Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            PlainText {
              id: hostChipText
              anchors.centerIn: parent
              text: strings.t(hostChip.modelData.labelKey) + " " + Commons.I18n.formatNumber(hostChip.count)
              color: hostChip.selected
                ? Commons.Color.popups.text
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.72)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption - 1
              font.bold: hostChip.selected
            }

            MouseArea {
              id: hostMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setHostFilter(hostChip.modelData.mode)
            }
          }
        }
      }

      // Subtle divider
      Rectangle {
        width: parent.width
        height: 1
        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.12)
      }

      // Error banner (non-fatal)
      BorderSurface {
        visible: root.errorText !== ""
        width: parent.width
        height: errText.implicitHeight + Style.space(10)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.14)
        borderSpec: Border.controlSpec("normal", Commons.Color.urgent, Commons.Color.urgent)

        PlainText {
          id: errText
          anchors.centerIn: parent
          width: parent.width - Style.space(14)
          text: root.errorText
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // Registered view info banner
      BorderSurface {
        visible: root.activeTab === "registered"
        width: parent.width
        height: regNoteTxt.implicitHeight + Style.space(10)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.08)
        borderSpec: Border.controlSpec("normal", Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.28), Commons.Color.accent)

        PlainText {
          id: regNoteTxt
          anchors.centerIn: parent
          width: parent.width - Style.space(16)
          text: strings.t("reg.note")
          color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.78)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption - 1
          wrapMode: Text.WordWrap
        }
      }

      // Registered empty state
      Item {
        visible: root.activeTab === "registered" && root.registeredList.length === 0
        width: parent.width
        height: Style.space(90)

        PlainText {
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          horizontalAlignment: Text.AlignHCenter
          text: strings.t("reg.empty")
          color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.68)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // Registered contests list (with 30m & 5m alarm status pills)
      Flickable {
        id: regFlick
        visible: root.activeTab === "registered" && root.registeredList.length > 0
        width: parent.width
        height: Math.min(regCol.implicitHeight, root.tagDrawerOpen ? Style.space(270) : Style.space(350))
        contentWidth: width
        contentHeight: regCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
          policy: regFlick.contentHeight > regFlick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        }

        Column {
          id: regCol
          width: regFlick.width
          spacing: Style.space(7)

          Repeater {
            model: root.registeredList

            delegate: BorderSurface {
              id: rCard
              required property var modelData
              readonly property bool liveNow: modelData.startSec <= root.nowSec && modelData.endSec > root.nowSec
              readonly property color platColor: root.platformAccentColor(modelData.platform || "")

              width: regCol.width
              height: rCardCol.implicitHeight + Style.space(16)
              radius: Style.cornerRadius
              color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.055)
              borderSpec: Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)

              Column {
                id: rCardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                spacing: Style.space(5)

                Item {
                  width: parent.width
                  height: Style.space(18)

                  Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(5)

                    Rectangle {
                      width: rPlatTxt.implicitWidth + Style.space(10)
                      height: Style.space(18)
                      radius: Math.max(3, Style.cornerRadius * 0.6)
                      color: Qt.rgba(rCard.platColor.r, rCard.platColor.g, rCard.platColor.b, 0.22)
                      border.width: 1
                      border.color: Qt.rgba(rCard.platColor.r, rCard.platColor.g, rCard.platColor.b, 0.55)

                      PlainText {
                        id: rPlatTxt
                        anchors.centerIn: parent
                        text: rCard.modelData.platform || ""
                        color: Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption - 1
                        font.bold: true
                      }
                    }

                    Rectangle {
                      width: rCatTxt.implicitWidth + Style.space(10)
                      height: Style.space(18)
                      radius: Math.max(3, Style.cornerRadius * 0.6)
                      color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.1)

                      PlainText {
                        id: rCatTxt
                        anchors.centerIn: parent
                        text: rCard.modelData.category || ""
                        color: Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption - 1
                        font.bold: true
                      }
                    }

                    Rectangle {
                      visible: rCard.modelData.hostType !== "official"
                      width: rExtTxt.implicitWidth + Style.space(8)
                      height: Style.space(18)
                      radius: Math.max(3, Style.cornerRadius * 0.6)
                      color: "transparent"
                      border.width: 1
                      border.color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.24)

                      PlainText {
                        id: rExtTxt
                        anchors.centerIn: parent
                        text: strings.t("badge.external")
                        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.72)
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption - 2
                      }
                    }
                  }

                  PlainText {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.countdownLabel(rCard.modelData)
                    color: rCard.liveNow ? Commons.Color.popups.text : Commons.Color.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                PlainText {
                  width: parent.width
                  text: rCard.modelData.name || ""
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                  wrapMode: Text.WordWrap
                  maximumLineCount: 2
                  elide: Text.ElideRight
                }

                PlainText {
                  width: parent.width
                  text: Model.formatStartTime(rCard.modelData.startSec, root.timezone)
                    + " · " + Model.formatDuration(rCard.modelData.durationSec)
                  color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.7)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }

                Item {
                  width: parent.width
                  height: Style.space(22)

                  Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(5)

                    Repeater {
                      model: [30, 5]

                      delegate: Rectangle {
                        required property int modelData
                        readonly property string key: "reg:" + rCard.modelData.id + "@" + modelData
                        readonly property bool isSent: root.sentReminders[key] !== undefined
                        readonly property bool isPassed: !isSent && (rCard.modelData.startSec - modelData * 60) <= root.nowSec

                        width: alarmTxt.implicitWidth + Style.space(10)
                        height: Style.space(18)
                        radius: Style.space(9)
                        color: (isSent || isPassed)
                          ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.06)
                          : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.2)
                        border.width: 1
                        border.color: (isSent || isPassed)
                          ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.14)
                          : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.5)

                        PlainText {
                          id: alarmTxt
                          anchors.centerIn: parent
                          text: isSent
                            ? strings.t("reg.pill.sent").arg(modelData)
                            : (isPassed ? strings.t("reg.pill.passed").arg(modelData) : strings.t("reg.pill.armed").arg(modelData))
                          color: (isSent || isPassed)
                            ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.45)
                            : Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 2
                          font.bold: !(isSent || isPassed)
                        }
                      }
                    }
                  }

                  Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(5)

                    BorderSurface {
                      width: unregTxt.implicitWidth + Style.space(10)
                      height: Style.space(20)
                      radius: Style.cornerRadius
                      color: unregMouse.containsMouse
                        ? Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.22)
                        : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08)
                      borderSpec: Border.none()

                      PlainText {
                        id: unregTxt
                        anchors.centerIn: parent
                        text: strings.t("reg.unregister")
                        color: Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption - 2
                      }

                      MouseArea {
                        id: unregMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleRegistered(rCard.modelData)
                      }
                    }

                    BorderSurface {
                      width: rOpenTxt.implicitWidth + Style.space(10)
                      height: Style.space(20)
                      radius: Style.cornerRadius
                      color: Qt.rgba(rCard.platColor.r, rCard.platColor.g, rCard.platColor.b, 0.22)
                      borderSpec: Border.none()

                      PlainText {
                        id: rOpenTxt
                        anchors.centerIn: parent
                        text: strings.t("action.open") + " 󰏌"
                        color: Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption - 2
                        font.bold: true
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openUrl(rCard.modelData.url, null)
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Loading / empty state
      Item {
        visible: root.activeTab === "upcoming" && root.filteredContests.length === 0
        width: parent.width
        height: Style.space(78)

        PlainText {
          anchors.centerIn: parent
          width: parent.width - Style.space(20)
          horizontalAlignment: Text.AlignHCenter
          text: root.loading ? strings.t("status.loading") : strings.t("status.empty")
          color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.68)
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }
      }

      // Scrollable contest list (segregated into Hosted by site vs External / sponsored)
      Flickable {
        id: listFlick
        visible: root.activeTab === "upcoming" && root.filteredContests.length > 0
        width: parent.width
        height: Math.min(listColumn.implicitHeight, root.tagDrawerOpen ? Style.space(245) : Style.space(325))
        contentWidth: width
        contentHeight: listColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
          policy: listFlick.contentHeight > listFlick.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        }

        Column {
          id: listColumn
          width: listFlick.width
          spacing: Style.space(7)

          Repeater {
            model: root.displayItems

            delegate: Item {
              id: rowDelegate
              required property var modelData
              readonly property bool isHeader: modelData.kind === "header"
              readonly property var contest: isHeader ? null : modelData.contest

              width: listColumn.width
              height: isHeader ? headerSection.implicitHeight : card.height

              // Section header ("Hosted by site" / "External / sponsored")
              Item {
                id: headerSection
                visible: rowDelegate.isHeader
                width: parent.width
                implicitHeight: Style.space(20)

                PlainText {
                  anchors.left: parent.left
                  anchors.bottom: parent.bottom
                  anchors.bottomMargin: Style.space(1)
                  text: rowDelegate.isHeader
                    ? (rowDelegate.modelData.label + " · " + Commons.I18n.formatNumber(rowDelegate.modelData.count))
                    : ""
                  color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.58)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 1
                  font.bold: true
                }
              }

              // Contest card
              BorderSurface {
                id: card
                visible: !rowDelegate.isHeader
                readonly property var cData: rowDelegate.contest || ({})
                readonly property bool liveNow: !!rowDelegate.contest && cData.startSec <= root.nowSec && cData.endSec > root.nowSec
                readonly property bool soonNow: !!rowDelegate.contest && !liveNow && (cData.startSec - root.nowSec) > 0 && (cData.startSec - root.nowSec) <= 3600
                readonly property bool muted: !!rowDelegate.contest && root.mutedIds[cData.id] === true
                readonly property bool matchesTags: !!rowDelegate.contest && Model.contestMatchesReminderTags(cData, root.reminderTags)
                readonly property bool willAlert: root.remindersEnabled && !muted && matchesTags
                readonly property bool isExternal: !!rowDelegate.contest && cData.hostType !== "official"
                readonly property color platColor: root.platformAccentColor(cData.platform || "")

                width: parent.width
                height: cardCol.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: cardMouse.containsMouse
                  ? Style.hoverFillFor(Commons.Color.popups.text, platColor)
                  : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, isExternal ? 0.035 : 0.055)
                borderSpec: liveNow
                  ? Border.controlSpec("hover-cursor", Commons.Color.urgent, Commons.Color.urgent)
                  : (cardMouse.containsMouse
                    ? Border.controlSpec("hover-cursor", platColor, platColor)
                    : Border.controlSpec("normal", Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, isExternal ? 0.1 : 0.15), platColor))

                Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

                MouseArea {
                  id: cardMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: if (rowDelegate.contest) root.openUrl(card.cData.url, root.registeredMap[card.cData.id] ? null : card.cData)
                }

                Column {
                  id: cardCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.space(10)
                  anchors.rightMargin: Style.space(10)
                  spacing: Style.space(5)

                  // Top meta row: platform badge, category badge, external badge, countdown/status, bell
                  Item {
                    width: parent.width
                    height: Style.space(20)

                    Row {
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(5)

                      // Platform badge
                      Rectangle {
                        width: platBadgeText.implicitWidth + Style.space(10)
                        height: Style.space(18)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: Qt.rgba(card.platColor.r, card.platColor.g, card.platColor.b, 0.22)
                        border.width: 1
                        border.color: Qt.rgba(card.platColor.r, card.platColor.g, card.platColor.b, 0.55)

                        PlainText {
                          id: platBadgeText
                          anchors.centerIn: parent
                          text: card.cData.platform || ""
                          color: Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 1
                          font.bold: true
                        }
                      }

                      // Category badge (Div. 3, Beginner, Regular, Starters, Weekly, etc.)
                      Rectangle {
                        width: catBadgeText.implicitWidth + Style.space(10)
                        height: Style.space(18)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.1)

                        PlainText {
                          id: catBadgeText
                          anchors.centerIn: parent
                          text: card.cData.category || ""
                          color: Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 1
                          font.bold: true
                        }
                      }

                      // External / sponsored indicator
                      Rectangle {
                        visible: card.isExternal
                        width: extBadgeText.implicitWidth + Style.space(8)
                        height: Style.space(18)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.24)

                        PlainText {
                          id: extBadgeText
                          anchors.centerIn: parent
                          text: strings.t("badge.external")
                          color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.72)
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 2
                        }
                      }

                      // Live / Soon badge
                      Rectangle {
                        visible: card.liveNow || card.soonNow
                        width: statusBadgeText.implicitWidth + Style.space(10)
                        height: Style.space(18)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.24)
                        border.width: 1
                        border.color: Qt.rgba(Commons.Color.urgent.r, Commons.Color.urgent.g, Commons.Color.urgent.b, 0.65)

                        PlainText {
                          id: statusBadgeText
                          anchors.centerIn: parent
                          text: card.liveNow ? strings.t("badge.live") : strings.t("badge.soon")
                          color: Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 1
                          font.bold: true
                        }
                      }
                    }

                    Row {
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(6)

                      PlainText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: rowDelegate.contest ? root.countdownLabel(card.cData) : ""
                        color: (card.liveNow || card.soonNow) ? Commons.Color.popups.text : Commons.Color.accent
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      // Per-contest reminder toggle button (lit only when reminders ON, unmuted, and tag matches)
                      Item {
                        width: Style.space(20)
                        height: Style.space(20)
                        anchors.verticalCenter: parent.verticalCenter

                        PlainText {
                          anchors.centerIn: parent
                          text: card.willAlert ? "󰂞" : "󰂜"
                          color: card.willAlert
                            ? Commons.Color.accent
                            : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, card.matchesTags ? 0.45 : 0.24)
                          font.family: Style.font.family
                          font.pixelSize: Style.font.body
                        }

                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: function(mouse) {
                            mouse.accepted = true
                            if (rowDelegate.contest) root.toggleContestMute(card.cData.id)
                          }
                        }
                      }
                    }
                  }

                  // Contest title
                  PlainText {
                    width: parent.width
                    text: card.cData.name || ""
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                  }

                  // Bottom row: time in IST/Local/UTC + duration + Register CTA
                  Item {
                    width: parent.width
                    height: Style.space(20)

                    PlainText {
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      width: parent.width - cardActionsRow.width - Style.space(8)
                      text: rowDelegate.contest
                        ? (Model.formatStartTime(card.cData.startSec, root.timezone)
                          + " · " + Model.formatDuration(card.cData.durationSec))
                        : ""
                      color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.7)
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }

                    Row {
                      id: cardActionsRow
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(5)

                      BorderSurface {
                        readonly property bool tracked: !!rowDelegate.contest && !!root.registeredMap[card.cData.id]
                        width: trackLbl.implicitWidth + Style.space(10)
                        height: Style.space(20)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: tracked
                          ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
                          : (trackMouse.containsMouse
                            ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                            : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08))
                        borderSpec: tracked
                          ? Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)
                          : Border.none()

                        PlainText {
                          id: trackLbl
                          anchors.centerIn: parent
                          text: parent.tracked ? strings.t("reg.tracked") : strings.t("reg.track")
                          color: Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 2
                          font.bold: parent.tracked
                        }

                        MouseArea {
                          id: trackMouse
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: function(mouse) {
                            mouse.accepted = true
                            if (rowDelegate.contest) root.toggleRegistered(card.cData)
                          }
                        }
                      }

                      Rectangle {
                        id: ctaPill
                        width: ctaText.implicitWidth + Style.space(12)
                        height: Style.space(20)
                        radius: Math.max(3, Style.cornerRadius * 0.6)
                        color: Qt.rgba(card.platColor.r, card.platColor.g, card.platColor.b, 0.18)

                        PlainText {
                          id: ctaText
                          anchors.centerIn: parent
                          text: (card.liveNow ? strings.t("action.open") : strings.t("action.register")) + " 󰏌"
                          color: Commons.Color.popups.text
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption - 1
                          font.bold: true
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Collapsible reminder tag filter drawer
      BorderSurface {
        visible: root.tagDrawerOpen
        width: parent.width
        height: tagCol.implicitHeight + Style.space(14)
        radius: Style.cornerRadius
        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.045)
        borderSpec: Border.controlSpec("normal", Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35), Commons.Color.accent)

        Column {
          id: tagCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          spacing: Style.space(6)

          Item {
            width: parent.width
            height: Style.space(18)

            PlainText {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("tags.title")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            BorderSurface {
              visible: root.reminderTags.length > 0
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              width: clearTagLbl.implicitWidth + Style.space(10)
              height: Style.space(18)
              radius: Style.cornerRadius
              color: clearTagMouse.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.1)
              borderSpec: Border.none()

              PlainText {
                id: clearTagLbl
                anchors.centerIn: parent
                text: strings.t("tags.clear")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.caption - 2
              }

              MouseArea {
                id: clearTagMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.clearReminderTags()
              }
            }
          }

          Flow {
            width: parent.width
            spacing: Style.space(5)

            Repeater {
              model: Model.REMINDER_TAGS

              delegate: BorderSurface {
                id: tagChip
                required property string modelData
                readonly property bool picked: root.reminderTags.indexOf(modelData) !== -1

                width: tagChipLbl.implicitWidth + Style.space(12)
                height: Style.space(20)
                radius: Math.max(3, Style.cornerRadius * 0.7)
                color: picked
                  ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.25)
                  : (tagChipMouse.containsMouse
                    ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                    : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.06))
                borderSpec: picked
                  ? Border.controlSpec("hover-cursor", Commons.Color.accent, Commons.Color.accent)
                  : Border.none()

                PlainText {
                  id: tagChipLbl
                  anchors.centerIn: parent
                  text: tagChip.modelData
                  color: tagChip.picked
                    ? Commons.Color.popups.text
                    : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.75)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption - 2
                  font.bold: tagChip.picked
                }

                MouseArea {
                  id: tagChipMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.toggleReminderTag(tagChip.modelData)
                }
              }
            }
          }

          PlainText {
            width: parent.width
            text: root.reminderTags.length === 0
              ? strings.t("tags.hint.all")
              : strings.t("tags.hint.filtered").arg(root.reminderTags.join(", "))
            color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.58)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 2
            wrapMode: Text.WordWrap
          }
        }
      }

      // Footer divider
      Rectangle {
        width: parent.width
        height: 1
        color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.12)
      }

      // Footer controls: Auto-refresh toggle, Alerts toggle, Updated timestamp, CSES quick link
      Item {
        id: footerRow
        width: parent.width
        height: Style.space(22)

        Row {
          id: footerLeft
          anchors.left: parent.left
          anchors.right: csesBtn.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)
          clip: true

          BorderSurface {
            width: autoLbl.implicitWidth + Style.space(10)
            height: Style.space(20)
            radius: Style.cornerRadius
            color: autoMouse.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, root.autoRefresh ? 0.14 : 0.05)
            borderSpec: Border.none()

            PlainText {
              id: autoLbl
              anchors.centerIn: parent
              text: root.autoRefresh ? strings.t("action.autorefresh.on") : strings.t("action.autorefresh.off")
              color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, root.autoRefresh ? 0.92 : 0.55)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption - 1
            }

            MouseArea {
              id: autoMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggleAutoRefresh()
            }
          }

          BorderSurface {
            width: alertLbl.implicitWidth + Style.space(10)
            height: Style.space(20)
            radius: Style.cornerRadius
            color: alertMouse.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, root.remindersEnabled ? 0.14 : 0.05)
            borderSpec: Border.none()

            PlainText {
              id: alertLbl
              anchors.centerIn: parent
              text: root.remindersEnabled ? strings.t("action.reminders.on") : strings.t("action.reminders.off")
              color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, root.remindersEnabled ? 0.92 : 0.55)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption - 1
            }

            MouseArea {
              id: alertMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggleRemindersEnabled()
            }
          }

          BorderSurface {
            width: tagsBtnLbl.implicitWidth + Style.space(10)
            height: Style.space(20)
            radius: Style.cornerRadius
            color: root.tagDrawerOpen || root.reminderTags.length > 0
              ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
              : (tagsBtnMouse.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08))
            borderSpec: root.tagDrawerOpen || root.reminderTags.length > 0
              ? Border.controlSpec("normal", Commons.Color.accent, Commons.Color.accent)
              : Border.none()

            PlainText {
              id: tagsBtnLbl
              anchors.centerIn: parent
              text: root.reminderTags.length > 0
                ? strings.t("tags.button.count").arg(Commons.I18n.formatNumber(root.reminderTags.length))
                : strings.t("tags.button")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.caption - 1
              font.bold: root.reminderTags.length > 0
            }

            MouseArea {
              id: tagsBtnMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.tagDrawerOpen = !root.tagDrawerOpen
            }
          }

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: root.lastUpdatedSec > 0
              ? strings.t("status.updated").arg(Model.formatClockTime(root.lastUpdatedSec, root.timezone))
              : strings.t("status.never")
            color: Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.52)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 1
            elide: Text.ElideRight
          }
        }

        BorderSurface {
          id: csesBtn
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: csesLbl.implicitWidth + Style.space(12)
          height: Style.space(20)
          radius: Style.cornerRadius
          color: csesMouse.containsMouse
            ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
            : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.1)
          borderSpec: Border.none()

          PlainText {
            id: csesLbl
            anchors.centerIn: parent
            text: strings.t("action.cses") + " 󰏌"
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.caption - 1
            font.bold: true
          }

          MouseArea {
            id: csesMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openUrl(Model.ENDPOINTS.CSES)
          }
        }
      }
    }
  }
}
