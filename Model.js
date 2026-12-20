.pragma library

var MAX_CONTESTS = 40
var MAX_TEXT_LEN = 140
var MAX_URL_LEN = 300
var MAX_STATE_BYTES = 65536       // 64 KB cap on local state file
var MAX_ATCODER_BYTES = 524288    // 512 KB cap on AtCoder HTML
var MAX_TBODY_LEN = 262144        // 256 KB cap on a single table body
var MAX_ROW_LEN = 8192            // 8 KB cap on a single table row
var MAX_TABLE_ROWS = 40
var MIN_VALID_EPOCH = 1577836800  // 2020-01-01T00:00:00Z
var MAX_VALID_EPOCH = 2524608000  // 2050-01-01T00:00:00Z
var MAX_DURATION_SEC = 86400 * 60 // 60 days

var ALLOWED_HOSTS = {
  "codeforces.com": true,
  "atcoder.jp": true,
  "www.codechef.com": true,
  "codechef.com": true,
  "leetcode.com": true,
  "cses.fi": true
}

var ENDPOINTS = {
  CF: "https://codeforces.com/api/contest.list?gym=false",
  AC: "https://atcoder.jp/contests/",
  CC: "https://www.codechef.com/api/list/contests/all?sort_by=START&sorting_order=asc&offset=0&mode=all",
  LC: "https://leetcode.com/graphql",
  CSES: "https://cses.fi/contests"
}

var LEETCODE_QUERY = '{"query":"{ upcomingContests { title titleSlug startTime duration } }"}'

var PLATFORM_ORDER = ["CF", "AC", "CC", "LC"]

var PLATFORM_NAMES = {
  CF: "Codeforces",
  AC: "AtCoder",
  CC: "CodeChef",
  LC: "LeetCode",
  CSES: "CSES"
}

var REMINDER_TAGS = [
  "Div. 1", "Div. 2", "Div. 3", "Div. 4",
  "Educational", "Global", "Special", "ICPC",
  "Beginner", "Regular", "Grand", "Heuristic",
  "Starters", "Cook-Off", "Lunchtime", "DSA",
  "Weekly", "Biweekly"
]

var REMINDER_TAG_SET = (function() {
  var map = {}
  for (var i = 0; i < REMINDER_TAGS.length; i++) map[REMINDER_TAGS[i]] = true
  return map
})()

var SHORT_DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
var SHORT_MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

var IST_OFFSET_SEC = 19800 // +05:30
var REGISTERED_LEADS = [30, 5] // minutes before start for registered contests

function stripControlChars(str) {
  return String(str || "").replace(/[\u0000-\u001F\u007F]/g, " ")
}

function decodeHtmlEntities(str) {
  return String(str || "")
    .replace(/&amp;/gi, "&")
    .replace(/&quot;/gi, '"')
    .replace(/&#0*39;/gi, "'")
    .replace(/&#x0*27;/gi, "'")
    .replace(/&apos;/gi, "'")
    .replace(/&nbsp;/gi, " ")
    .replace(/&lt;|&#0*60;|&#x0*3c;/gi, "<")
    .replace(/&gt;|&#0*62;|&#x0*3e;/gi, ">")
}

function stripTags(str) {
  var out = String(str || "")
  var prev = ""
  var guard = 0
  while (out !== prev && guard < 4) {
    prev = out
    out = out.replace(/<[^>]*>/g, "")
    guard++
  }
  return out
}

// Safe display text for Text.PlainText sinks. Removes HTML tags and control chars,
// collapses whitespace, and enforces a strict length cap.
function cleanDisplayText(value, maxLen) {
  var cap = maxLen > 0 ? maxLen : MAX_TEXT_LEN
  var s = String(value === undefined || value === null ? "" : value)
  s = stripTags(s)
  s = decodeHtmlEntities(s)
  s = stripTags(s)
  s = stripControlChars(s).replace(/\s+/g, " ").trim()
  if (s.length > cap) s = s.slice(0, cap - 1).trim() + "…"
  return s
}

// Extra neutralization for shared sinks whose internal Text format we cannot force
// to PlainText (e.g. tooltips or notification daemons using AutoText/Pango markup).
function neutralizeMarkup(value, maxLen) {
  var s = cleanDisplayText(value, maxLen)
  s = s.replace(/&/g, "and")
  s = s.replace(/</g, "‹").replace(/>/g, "›")
  return s
}

function isValidEpoch(sec) {
  var n = Number(sec)
  return isFinite(n) && n >= MIN_VALID_EPOCH && n <= MAX_VALID_EPOCH
}

function isValidDuration(sec) {
  var n = Number(sec)
  return isFinite(n) && n > 0 && n <= MAX_DURATION_SEC
}

function safeId(value, maxLen) {
  var cap = maxLen > 0 ? maxLen : 80
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[^A-Za-z0-9._:-]/g, "")
  return s.slice(0, cap)
}

function safeContestUrl(url) {
  var s = String(url || "").trim()
  if (!s || s.length > MAX_URL_LEN) return ""
  if (/[\s\u0000-\u001F\u007F]/.test(s)) return ""
  var m = /^https:\/\/([A-Za-z0-9.-]+)(\/[^\\]*)?$/.exec(s)
  if (!m) return ""
  var host = m[1].toLowerCase()
  if (host.indexOf("@") !== -1) return ""
  if (!ALLOWED_HOSTS[host]) return ""
  return s
}

function safeTimezone(tz) {
  var s = String(tz || "").trim().toUpperCase()
  if (s === "UTC") return "UTC"
  if (s === "LOCAL") return "local"
  return "IST"
}

function nextTimezone(tz) {
  var cur = safeTimezone(tz)
  if (cur === "IST") return "local"
  if (cur === "local") return "UTC"
  return "IST"
}

function classifyCodeforces(name) {
  var n = String(name || "")
  if (/Div\.?\s*1\s*\+\s*Div\.?\s*2|Div\.?\s*1\s*\+\s*2/i.test(n)) return "Div. 1+2"
  if (/Educational/i.test(n)) return "Educational"
  if (/Div\.?\s*4/i.test(n)) return "Div. 4"
  if (/Div\.?\s*3/i.test(n)) return "Div. 3"
  if (/Div\.?\s*2/i.test(n)) return "Div. 2"
  if (/Div\.?\s*1/i.test(n)) return "Div. 1"
  if (/Global Round/i.test(n)) return "Global"
  if (/ICPC/i.test(n)) return "ICPC"
  if (/Kotlin/i.test(n)) return "Kotlin"
  if (/Hello\s+\d{4}|Good Bye\s+\d{4}/i.test(n)) return "Special"
  if (/Online Challenge/i.test(n)) return "Challenge"
  return "Rated"
}

function classifyAtCoder(slug, title, ratedRange) {
  var s = String(slug || "").toLowerCase()
  var t = String(title || "")
  var cat = "Contest"
  if (/^abc\d+/.test(s) || /Beginner Contest/i.test(t)) cat = "Beginner"
  else if (/^arc\d+/.test(s) || /Regular Contest/i.test(t)) cat = "Regular"
  else if (/^agc\d+/.test(s) || /Grand Contest/i.test(t)) cat = "Grand"
  else if (/^ahc\d+/.test(s) || /Heuristic Contest/i.test(t)) cat = "Heuristic"

  var r = cleanDisplayText(ratedRange, 24).replace(/\s*-\s*/g, "-")
  if (r && r !== "-" && r !== "All" && cat !== "Heuristic") {
    return cat + " · " + r
  }
  return cat
}

function classifyCodeChef(name, code) {
  var n = String(name || "")
  var c = String(code || "").toUpperCase()
  if (/Starters/i.test(n) || /^START\d+/.test(c)) return "Starters"
  if (/Cook[- ]?Off/i.test(n) || /^COOK\d+/.test(c)) return "Cook-Off"
  if (/Lunchtime/i.test(n) || /^LTIME\d+/.test(c)) return "Lunchtime"
  if (/DSA Challenge/i.test(n) || /DSAMONDAY/i.test(c)) return "DSA"
  if (/Long Challenge/i.test(n)) return "Long"
  if (/Rated/i.test(n)) return "Rated"
  return "Contest"
}

function classifyLeetCode(title, slug) {
  var combined = String(title || "") + " " + String(slug || "")
  if (/biweekly/i.test(combined)) return "Biweekly"
  if (/weekly/i.test(combined)) return "Weekly"
  return "Contest"
}

// Segregates site-hosted official rounds ("official") from externally hosted,
// online-mirror, university, or company-sponsored contests ("external").
function classifyHost(platform, name, codeOrSlug) {
  var n = String(name || "").trim()
  var c = String(codeOrSlug || "").trim()
  var cl = c.toLowerCase()
  var cu = c.toUpperCase()

  if (platform === "CF") {
    if (/online mirror|powered by|icpc|kotlin heroes|pinely|codeton|\bepic\b|rayan|mirror|university|school|cup\b|championship|challenge/i.test(n)) {
      return "external"
    }
    if (/^(Educational\s+)?Codeforces\s+(Beta\s+|Global\s+)?Round\b|^Hello\s+\d{4}\b|^Good Bye\s+\d{4}\b/i.test(n)) {
      return "official"
    }
    return "external"
  }

  if (platform === "AC") {
    // AtCoder's own series start with "AtCoder " (e.g. AtCoder Beginner/Regular/Grand/Heuristic
    // Contest, or AtCoder Goods Programming Contest). Company-sponsored titles prefix the
    // sponsor's name (e.g. "UNIQUE VISION Programming Contest ... (AtCoder Beginner Contest 489)").
    if (/^AtCoder\s+/i.test(n)) return "official"
    return "external"
  }

  if (platform === "CC") {
    if (/online mirror|powered by|icpc|university|college|collegiate|chapter/i.test(n)) {
      return "external"
    }
    if (/^(START|COOK|LTIME|DSAMONDAY)\d+/i.test(cu) || /^(Starters|Cook[- ]?Off|Lunchtime|Long Challenge|Monday Munch\s*-\s*DSA Challenge)\b/i.test(n)) {
      return "official"
    }
    return "external"
  }

  if (platform === "LC") {
    if (/^(weekly|biweekly)-contest-/i.test(cl) || /^(Weekly|Biweekly)\s+Contest\b/i.test(n)) {
      return "official"
    }
    return "external"
  }

  return "external"
}

function addUniqueTag(arr, tag) {
  if (tag && REMINDER_TAG_SET[tag] && arr.indexOf(tag) === -1) arr.push(tag)
}

// Extracts normalized reminder tags so e.g. "Div. 1 + Div. 2" matches both
// "Div. 1" and "Div. 2", and sponsored AtCoder Beginner contests match "Beginner".
function extractTags(platform, name, codeOrSlug) {
  var n = String(name || "")
  var s = String(codeOrSlug || "").toLowerCase()
  var tags = []

  if (platform === "CF") {
    if (/Div\.?\s*1\s*\+\s*Div\.?\s*2|Div\.?\s*1\s*\+\s*2/i.test(n)) {
      addUniqueTag(tags, "Div. 1")
      addUniqueTag(tags, "Div. 2")
    } else {
      if (/Div\.?\s*1\b/i.test(n)) addUniqueTag(tags, "Div. 1")
      if (/Div\.?\s*2\b/i.test(n)) addUniqueTag(tags, "Div. 2")
    }
    if (/Div\.?\s*3\b/i.test(n)) addUniqueTag(tags, "Div. 3")
    if (/Div\.?\s*4\b/i.test(n)) addUniqueTag(tags, "Div. 4")
    if (/Educational/i.test(n)) addUniqueTag(tags, "Educational")
    if (/Global Round/i.test(n)) addUniqueTag(tags, "Global")
    if (/Hello\s+\d{4}|Good Bye\s+\d{4}/i.test(n)) addUniqueTag(tags, "Special")
    if (/ICPC/i.test(n)) addUniqueTag(tags, "ICPC")
  } else if (platform === "AC") {
    if (/^abc\d+/.test(s) || /Beginner Contest/i.test(n)) addUniqueTag(tags, "Beginner")
    if (/^arc\d+/.test(s) || /Regular Contest/i.test(n)) addUniqueTag(tags, "Regular")
    if (/^agc\d+/.test(s) || /Grand Contest/i.test(n)) addUniqueTag(tags, "Grand")
    if (/^ahc\d+/.test(s) || /Heuristic Contest/i.test(n)) addUniqueTag(tags, "Heuristic")
  } else if (platform === "CC") {
    if (/Starters/i.test(n) || /^start\d+/.test(s)) addUniqueTag(tags, "Starters")
    if (/Cook[- ]?Off/i.test(n) || /^cook\d+/.test(s)) addUniqueTag(tags, "Cook-Off")
    if (/Lunchtime/i.test(n) || /^ltime\d+/.test(s)) addUniqueTag(tags, "Lunchtime")
    if (/DSA Challenge/i.test(n) || /dsamonday/i.test(s)) addUniqueTag(tags, "DSA")
  } else if (platform === "LC") {
    if (/biweekly/i.test(n) || /biweekly/i.test(s)) addUniqueTag(tags, "Biweekly")
    else if (/weekly/i.test(n) || /weekly/i.test(s)) addUniqueTag(tags, "Weekly")
  }

  return tags
}

function normalizeReminderTags(arr) {
  if (!Array.isArray(arr) || arr.length === 0) return []
  var out = []
  for (var i = 0; i < arr.length && out.length < REMINDER_TAGS.length; i++) {
    var t = cleanDisplayText(arr[i], 24)
    if (REMINDER_TAG_SET[t] && out.indexOf(t) === -1) out.push(t)
  }
  return out
}

function safeHostFilter(mode) {
  var m = String(mode || "").trim().toLowerCase()
  if (m === "official" || m === "external") return m
  return "all"
}

function contestMatchesReminderTags(contest, reminderTags) {
  if (!Array.isArray(reminderTags) || reminderTags.length === 0) return true
  if (!contest || !Array.isArray(contest.tags) || contest.tags.length === 0) return false
  for (var i = 0; i < contest.tags.length; i++) {
    if (reminderTags.indexOf(contest.tags[i]) !== -1) return true
  }
  return false
}

function makeContest(platform, rawId, name, category, startSec, durationSec, url, isLive) {
  var idPart = safeId(rawId, 64)
  if (!idPart) return null
  if (!isValidEpoch(startSec) || !isValidDuration(durationSec)) return null
  var validUrl = safeContestUrl(url)
  if (!validUrl) return null
  var cleanName = cleanDisplayText(name, MAX_TEXT_LEN)
  if (!cleanName) return null
  var cleanCat = cleanDisplayText(category, 32) || "Contest"
  var hostType = classifyHost(platform, cleanName, idPart)
  var tags = extractTags(platform, cleanName, idPart)
  return {
    id: platform + ":" + idPart,
    platform: platform,
    platformName: PLATFORM_NAMES[platform] || platform,
    name: cleanName,
    category: cleanCat,
    hostType: hostType,
    isOfficial: hostType === "official",
    tags: tags,
    startSec: Math.floor(Number(startSec)),
    durationSec: Math.floor(Number(durationSec)),
    endSec: Math.floor(Number(startSec)) + Math.floor(Number(durationSec)),
    url: validUrl,
    isLive: !!isLive
  }
}

function parseCodeforces(jsonText, nowSec) {
  if (!jsonText || typeof jsonText !== "string" || jsonText.length > 2 * 1024 * 1024) return []
  var parsed
  try { parsed = JSON.parse(jsonText) } catch (e) { return [] }
  if (!parsed || parsed.status !== "OK" || !Array.isArray(parsed.result)) return []

  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var out = []
  var list = parsed.result
  for (var i = 0; i < list.length && i < 2000 && out.length < 30; i++) {
    var item = list[i]
    if (!item || typeof item !== "object") continue
    var phase = String(item.phase || "")
    if (phase !== "BEFORE" && phase !== "CODING") continue
    var cid = Number(item.id)
    if (!isFinite(cid) || cid <= 0 || Math.floor(cid) !== cid) continue
    var startSec = Number(item.startTimeSeconds)
    var durSec = Number(item.durationSeconds)
    if (!isValidEpoch(startSec) || !isValidDuration(durSec)) continue
    if (startSec + durSec < now) continue

    var live = phase === "CODING" || (startSec <= now && startSec + durSec > now)
    var url = live
      ? "https://codeforces.com/contest/" + cid
      : "https://codeforces.com/contestRegistration/" + cid
    var cat = classifyCodeforces(item.name)
    var c = makeContest("CF", String(cid), item.name, cat, startSec, durSec, url, live)
    if (c) out.push(c)
  }
  return out
}

// Parses timestamps like "2026-12-20 21:00:00+0900" or "2026-12-20 21:00:00+09:00"
function parseOffsetTimestamp(raw) {
  var m = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})([+-])(\d{2}):?(\d{2})$/.exec(String(raw || "").trim())
  if (!m) return NaN
  var y = Number(m[1]), mo = Number(m[2]), d = Number(m[3])
  var hh = Number(m[4]), mm = Number(m[5]), ss = Number(m[6])
  var sign = m[7] === "-" ? -1 : 1
  var offSec = sign * (Number(m[8]) * 3600 + Number(m[9]) * 60)
  var utcMs = Date.UTC(y, mo - 1, d, hh, mm, ss)
  return Math.floor(utcMs / 1000) - offSec
}

function parseDurationHHMM(raw) {
  var m = /^(\d{1,3}):(\d{2})$/.exec(String(raw || "").trim())
  if (!m) return NaN
  return Number(m[1]) * 3600 + Number(m[2]) * 60
}

// Strict linear-time (indexOf-based) HTML tag extraction — avoids regex backtracking
// on malformed responses with missing closing tags.
function extractTagSlice(src, lower, fromIdx, openPrefix, closeTag, maxLen) {
  var openStart = lower.indexOf(openPrefix, fromIdx)
  if (openStart === -1) return null
  var openEnd = lower.indexOf(">", openStart + openPrefix.length)
  if (openEnd === -1) return null
  var contentStart = openEnd + 1
  var closeStart = lower.indexOf(closeTag, contentStart)
  if (closeStart === -1) return null
  if (maxLen > 0 && (closeStart - contentStart) > maxLen) {
    return { skipped: true, nextIdx: closeStart + closeTag.length, content: "" }
  }
  return {
    skipped: false,
    nextIdx: closeStart + closeTag.length,
    content: src.slice(contentStart, closeStart)
  }
}

function extractCells(row, maxCells) {
  var lower = row.toLowerCase()
  var cells = []
  var pos = 0
  while (cells.length < maxCells) {
    var td = extractTagSlice(row, lower, pos, "<td", "</td>", MAX_ROW_LEN)
    if (!td) break
    cells.push(td.skipped ? "" : td.content)
    pos = td.nextIdx
  }
  return cells
}

function parseAtCoderTable(htmlText, htmlLower, tableId, nowSec, forceLive) {
  var needle = 'id="' + tableId.toLowerCase() + '"'
  var idIdx = htmlLower.indexOf(needle)
  if (idIdx === -1) return []
  var tbody = extractTagSlice(htmlText, htmlLower, idIdx, "<tbody", "</tbody>", MAX_TBODY_LEN)
  if (!tbody || tbody.skipped || !tbody.content) return []

  var body = tbody.content
  var bodyLower = body.toLowerCase()
  var out = []
  var pos = 0
  var seenRows = 0

  while (seenRows < MAX_TABLE_ROWS && out.length < 20) {
    var tr = extractTagSlice(body, bodyLower, pos, "<tr", "</tr>", MAX_ROW_LEN)
    if (!tr) break
    pos = tr.nextIdx
    seenRows++
    if (tr.skipped || !tr.content) continue

    var row = tr.content
    var rowLower = row.toLowerCase()

    var timeTag = extractTagSlice(row, rowLower, 0, "<time", "</time>", 64)
    if (!timeTag || timeTag.skipped || !timeTag.content) continue
    var startSec = parseOffsetTimestamp(cleanDisplayText(timeTag.content, 48))

    var slug = ""
    var titleRaw = ""
    var linkPos = 0
    for (var li = 0; li < 6; li++) {
      var aOpen = rowLower.indexOf("<a", linkPos)
      if (aOpen === -1) break
      var aEnd = rowLower.indexOf(">", aOpen + 2)
      if (aEnd === -1) break
      var aClose = rowLower.indexOf("</a>", aEnd + 1)
      if (aClose === -1) break
      var attrs = row.slice(aOpen, aEnd + 1)
      var hrefM = /href=["']\/contests\/([A-Za-z0-9_-]{1,64})["']/i.exec(attrs)
      if (hrefM) {
        slug = hrefM[1]
        titleRaw = row.slice(aEnd + 1, aClose)
        break
      }
      linkPos = aClose + 4
    }
    if (!slug || !titleRaw) continue

    var title = cleanDisplayText(titleRaw, MAX_TEXT_LEN)
    // Fix AtCoder's occasional missing space before "AtCoder" inside sponsor parens
    title = title.replace(/([a-z])(AtCoder )/g, "$1 $2")

    var tds = extractCells(row, 6)
    var durRaw = tds.length >= 3 ? cleanDisplayText(tds[2], 16) : ""
    var rangeRaw = tds.length >= 4 ? cleanDisplayText(tds[3], 24) : ""
    var durSec = parseDurationHHMM(durRaw)
    if (!isValidEpoch(startSec) || !isValidDuration(durSec)) continue
    if (startSec + durSec < nowSec) continue

    var live = forceLive || (startSec <= nowSec && startSec + durSec > nowSec)
    var url = "https://atcoder.jp/contests/" + slug
    var cat = classifyAtCoder(slug, title, rangeRaw)
    var c = makeContest("AC", slug, title, cat, startSec, durSec, url, live)
    if (c) out.push(c)
  }
  return out
}

function parseAtCoder(htmlText, nowSec) {
  if (!htmlText || typeof htmlText !== "string" || htmlText.length > MAX_ATCODER_BYTES) return []
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var htmlLower = htmlText.toLowerCase()
  var active = parseAtCoderTable(htmlText, htmlLower, "contest-table-action", now, true)
  var upcoming = parseAtCoderTable(htmlText, htmlLower, "contest-table-upcoming", now, false)
  return active.concat(upcoming)
}

function parseCodeChefList(arr, now, forceLive) {
  if (!Array.isArray(arr)) return []
  var out = []
  for (var i = 0; i < arr.length && i < 200 && out.length < 20; i++) {
    var item = arr[i]
    if (!item || typeof item !== "object") continue
    var code = safeId(item.contest_code, 40)
    if (!code) continue
    var startSec = parseOffsetTimestamp(item.contest_start_date_iso)
    if (!isFinite(startSec)) {
      var parsedMs = Date.parse(String(item.contest_start_date_iso || ""))
      if (isFinite(parsedMs)) startSec = Math.floor(parsedMs / 1000)
    }
    var durMin = Number(item.contest_duration)
    var durSec = isFinite(durMin) && durMin > 0 ? durMin * 60 : NaN
    if (!isFinite(durSec) && item.contest_end_date_iso) {
      var endSec = parseOffsetTimestamp(item.contest_end_date_iso)
      if (!isFinite(endSec)) {
        var endMs = Date.parse(String(item.contest_end_date_iso || ""))
        if (isFinite(endMs)) endSec = Math.floor(endMs / 1000)
      }
      if (isFinite(endSec) && endSec > startSec) durSec = endSec - startSec
    }
    if (!isValidEpoch(startSec) || !isValidDuration(durSec)) continue
    if (startSec + durSec < now) continue

    var live = forceLive || (startSec <= now && startSec + durSec > now)
    var url = "https://www.codechef.com/" + code
    var cat = classifyCodeChef(item.contest_name, code)
    var c = makeContest("CC", code, item.contest_name, cat, startSec, durSec, url, live)
    if (c) out.push(c)
  }
  return out
}

function parseCodeChef(jsonText, nowSec) {
  if (!jsonText || typeof jsonText !== "string" || jsonText.length > 2 * 1024 * 1024) return []
  var parsed
  try { parsed = JSON.parse(jsonText) } catch (e) { return [] }
  if (!parsed || typeof parsed !== "object") return []
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var live = parseCodeChefList(parsed.present_contests, now, true)
  var future = parseCodeChefList(parsed.future_contests, now, false)
  return live.concat(future)
}

function parseLeetCode(jsonText, nowSec) {
  if (!jsonText || typeof jsonText !== "string" || jsonText.length > 1024 * 1024) return []
  var parsed
  try { parsed = JSON.parse(jsonText) } catch (e) { return [] }
  if (!parsed || !parsed.data || !Array.isArray(parsed.data.upcomingContests)) return []
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var list = parsed.data.upcomingContests
  var out = []
  for (var i = 0; i < list.length && i < 100 && out.length < 15; i++) {
    var item = list[i]
    if (!item || typeof item !== "object") continue
    var slug = safeId(item.titleSlug, 64)
    if (!slug) continue
    var startSec = Number(item.startTime)
    var durSec = Number(item.duration)
    if (!isValidEpoch(startSec) || !isValidDuration(durSec)) continue
    if (startSec + durSec < now) continue

    var live = startSec <= now && startSec + durSec > now
    var url = "https://leetcode.com/contest/" + slug
    var cat = classifyLeetCode(item.title, slug)
    var c = makeContest("LC", slug, item.title, cat, startSec, durSec, url, live)
    if (c) out.push(c)
  }
  return out
}

function mergeContests(byPlatform, nowSec, enabledPlatforms) {
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var allow = {}
  if (Array.isArray(enabledPlatforms) && enabledPlatforms.length > 0) {
    for (var k = 0; k < enabledPlatforms.length; k++) {
      allow[String(enabledPlatforms[k]).toUpperCase()] = true
    }
  } else {
    for (var d = 0; d < PLATFORM_ORDER.length; d++) allow[PLATFORM_ORDER[d]] = true
  }

  var seen = {}
  var merged = []
  for (var p = 0; p < PLATFORM_ORDER.length; p++) {
    var plat = PLATFORM_ORDER[p]
    if (!allow[plat]) continue
    var arr = byPlatform && Array.isArray(byPlatform[plat]) ? byPlatform[plat] : []
    for (var i = 0; i < arr.length; i++) {
      var c = arr[i]
      if (!c || !c.id || seen[c.id]) continue
      if (c.endSec <= now) continue
      seen[c.id] = true
      var liveNow = c.startSec <= now && c.endSec > now
      merged.push({
        id: c.id,
        platform: c.platform,
        platformName: c.platformName,
        name: c.name,
        category: c.category,
        hostType: c.hostType === "official" ? "official" : "external",
        isOfficial: c.hostType === "official",
        tags: Array.isArray(c.tags) ? c.tags : extractTags(c.platform, c.name, c.id.split(":").slice(1).join(":")),
        startSec: c.startSec,
        durationSec: c.durationSec,
        endSec: c.endSec,
        url: c.url,
        isLive: liveNow
      })
    }
  }

  merged.sort(function(a, b) {
    if (a.isLive !== b.isLive) return a.isLive ? -1 : 1
    if (a.isLive) return a.endSec - b.endSec
    if (a.startSec !== b.startSec) return a.startSec - b.startSec
    return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0)
  })

  if (merged.length > MAX_CONTESTS) merged = merged.slice(0, MAX_CONTESTS)
  return merged
}

function pad2(n) {
  return (n < 10 ? "0" : "") + n
}

function format12Hour(h24, m) {
  var ampm = h24 >= 12 ? "PM" : "AM"
  var h12 = h24 % 12
  if (h12 === 0) h12 = 12
  return h12 + ":" + pad2(m) + " " + ampm
}

function formatStartTime(epochSec, tzMode) {
  if (!isValidEpoch(epochSec)) return ""
  var mode = safeTimezone(tzMode)
  var d, dayName, dayNum, monthName, h, m, label
  if (mode === "IST") {
    d = new Date((epochSec + IST_OFFSET_SEC) * 1000)
    dayName = SHORT_DAYS[d.getUTCDay()]
    dayNum = d.getUTCDate()
    monthName = SHORT_MONTHS[d.getUTCMonth()]
    h = d.getUTCHours()
    m = d.getUTCMinutes()
    label = "IST"
  } else if (mode === "UTC") {
    d = new Date(epochSec * 1000)
    dayName = SHORT_DAYS[d.getUTCDay()]
    dayNum = d.getUTCDate()
    monthName = SHORT_MONTHS[d.getUTCMonth()]
    h = d.getUTCHours()
    m = d.getUTCMinutes()
    label = "UTC"
  } else {
    d = new Date(epochSec * 1000)
    dayName = SHORT_DAYS[d.getDay()]
    dayNum = d.getDate()
    monthName = SHORT_MONTHS[d.getMonth()]
    h = d.getHours()
    m = d.getMinutes()
    label = ""
  }
  var timePart = format12Hour(h, m)
  return dayName + ", " + dayNum + " " + monthName + " · " + timePart + (label ? " " + label : "")
}

function formatClockTime(epochSec, tzMode) {
  if (!isValidEpoch(epochSec)) return ""
  var mode = safeTimezone(tzMode)
  var d, h, m, label
  if (mode === "IST") {
    d = new Date((epochSec + IST_OFFSET_SEC) * 1000)
    h = d.getUTCHours()
    m = d.getUTCMinutes()
    label = " IST"
  } else if (mode === "UTC") {
    d = new Date(epochSec * 1000)
    h = d.getUTCHours()
    m = d.getUTCMinutes()
    label = " UTC"
  } else {
    d = new Date(epochSec * 1000)
    h = d.getHours()
    m = d.getMinutes()
    label = ""
  }
  return format12Hour(h, m) + label
}

function formatDuration(durSec) {
  var totalMin = Math.round(Number(durSec) / 60)
  if (!isFinite(totalMin) || totalMin <= 0) return ""
  var h = Math.floor(totalMin / 60)
  var m = totalMin % 60
  if (h >= 24) {
    var days = Math.floor(h / 24)
    var rh = h % 24
    return rh > 0 ? (days + "d " + rh + "h") : (days + "d")
  }
  if (h > 0 && m > 0) return h + "h " + m + "m"
  if (h > 0) return h + "h"
  return m + "m"
}

function formatCountdown(diffSec, includeSeconds) {
  var s = Math.max(0, Math.floor(Number(diffSec) || 0))
  var days = Math.floor(s / 86400)
  var hrs = Math.floor((s % 86400) / 3600)
  var mins = Math.floor((s % 3600) / 60)
  var secs = s % 60
  if (days > 0) return days + "d " + hrs + "h"
  if (hrs > 0) return hrs + "h " + mins + "m"
  if (mins > 0) return includeSeconds ? (mins + "m " + secs + "s") : (mins + "m")
  return secs + "s"
}

// Normalizes reminder lead times: unique positive integers sorted descending, max 4.
function normalizeLeadMinutes(arr) {
  if (!Array.isArray(arr) || arr.length === 0) return [60, 15]
  var seen = {}
  var out = []
  for (var i = 0; i < arr.length; i++) {
    var n = Math.floor(Number(arr[i]))
    if (!isFinite(n) || n < 1 || n > 1440 || seen[n]) continue
    seen[n] = true
    out.push(n)
  }
  if (out.length === 0) return [60, 15]
  out.sort(function(a, b) { return b - a })
  return out.slice(0, 4)
}

// Determines which reminders should fire right now without repeating already-sent ones.
// If reminderTags is non-empty, only contests matching at least one tag trigger alerts.
// Registered contests are skipped here because they use exact 30m & 5m reminders.
function findDueReminders(contests, nowSec, leadMinutes, sentMap, mutedMap, reminderTags, registeredMap) {
  if (!Array.isArray(contests) || contests.length === 0) return []
  var leads = normalizeLeadMinutes(leadMinutes)
  var tags = normalizeReminderTags(reminderTags)
  var sent = sentMap || {}
  var muted = mutedMap || {}
  var reg = registeredMap || {}
  var due = []

  for (var i = 0; i < contests.length; i++) {
    var c = contests[i]
    if (!c || !c.id || muted[c.id] || reg[c.id]) continue
    if (!contestMatchesReminderTags(c, tags)) continue
    var diff = c.startSec - nowSec

    // Live transition reminder (within first 5 minutes after start)
    if (diff <= 0 && diff > -300) {
      var liveKey = c.id + "@0"
      if (!sent[liveKey]) {
        due.push({ key: liveKey, contest: c, leadMin: 0, diffSec: diff })
      }
      continue
    }

    if (diff <= 0) continue

    // Find the smallest lead window we are currently inside so a fresh start
    // doesn't fire both 60m AND 15m simultaneously.
    var matchedLead = -1
    for (var j = leads.length - 1; j >= 0; j--) {
      if (diff <= leads[j] * 60) {
        matchedLead = leads[j]
        break
      }
    }
    if (matchedLead > 0) {
      var key = c.id + "@" + matchedLead
      if (!sent[key]) {
        due.push({ key: key, contest: c, leadMin: matchedLead, diffSec: diff })
      }
    }
  }
  return due
}

// Refreshes registered contest snapshots from live data and drops contests that ended >6h ago.
function syncRegistered(registeredMap, liveContests, nowSec) {
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var liveById = {}
  if (Array.isArray(liveContests)) {
    for (var i = 0; i < liveContests.length; i++) {
      if (liveContests[i] && liveContests[i].id) liveById[liveContests[i].id] = liveContests[i]
    }
  }
  var out = {}
  var keys = Object.keys(registeredMap || {})
  for (var j = 0; j < keys.length && j < 100; j++) {
    var id = safeId(keys[j], 80)
    if (!id) continue
    var existing = registeredMap[keys[j]]
    if (!existing || typeof existing !== "object" || !existing.id) continue
    var fresh = liveById[id]
    var source = fresh || existing
    var validUrl = safeContestUrl(source.url)
    if (!validUrl || !isValidEpoch(source.startSec) || !isValidDuration(source.durationSec)) continue
    var endSec = Math.floor(Number(source.startSec)) + Math.floor(Number(source.durationSec))
    if (endSec + 21600 < now) continue
    out[id] = {
      id: id,
      platform: cleanDisplayText(source.platform, 8),
      platformName: cleanDisplayText(source.platformName || PLATFORM_NAMES[source.platform] || source.platform, 24),
      name: cleanDisplayText(source.name, MAX_TEXT_LEN),
      category: cleanDisplayText(source.category, 32) || "Contest",
      hostType: source.hostType === "official" ? "official" : "external",
      isOfficial: source.hostType === "official",
      tags: Array.isArray(source.tags) ? source.tags : extractTags(source.platform, source.name, id.split(":").slice(1).join(":")),
      startSec: Math.floor(Number(source.startSec)),
      durationSec: Math.floor(Number(source.durationSec)),
      endSec: endSec,
      url: validUrl,
      isLive: Math.floor(Number(source.startSec)) <= now && endSec > now,
      registeredAt: isFinite(Number(existing.registeredAt)) ? Math.floor(Number(existing.registeredAt)) : now
    }
  }
  return out
}

// Exact 30 min & 5 min reminders for registered contests (ignores reminderTags filter).
function findDueRegisteredReminders(registeredMap, nowSec, sentMap) {
  var now = isFinite(nowSec) ? nowSec : Math.floor(Date.now() / 1000)
  var reg = registeredMap || {}
  var sent = sentMap || {}
  var due = []
  var keys = Object.keys(reg)
  for (var i = 0; i < keys.length; i++) {
    var c = reg[keys[i]]
    if (!c || !c.id || !isValidEpoch(c.startSec)) continue
    var diff = c.startSec - now
    if (diff <= 0) continue

    // Check smallest lead window first (5m, then 30m) so registering at T-20m
    // doesn't spuriously fire the 30m alert.
    var matchedLead = -1
    for (var j = REGISTERED_LEADS.length - 1; j >= 0; j--) {
      if (diff <= REGISTERED_LEADS[j] * 60) {
        matchedLead = REGISTERED_LEADS[j]
        break
      }
    }
    if (matchedLead > 0) {
      var key = "reg:" + c.id + "@" + matchedLead
      if (!sent[key]) {
        due.push({ key: key, contest: c, leadMin: matchedLead, diffSec: diff })
      }
    }
  }
  return due
}
