#!/usr/bin/env node
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const modelPath = path.join(__dirname, "..", "Model.js");
const source = fs.readFileSync(modelPath, "utf8").replace(/^\s*\.pragma\s+library\s*$/m, "");
const ctx = vm.createContext({ Date, Math, Number, String, Array, Object, JSON, RegExp, isFinite, NaN });
vm.runInContext(source, ctx, { filename: "Model.js" });

const M = ctx;

// 1. Markup neutralization & PlainText sanitization (plugin safety regression tests)
assert.strictEqual(
  M.cleanDisplayText('<img src="https://example.invalid/tracker">Codeforces Round 999 (Div. 3)'),
  "Codeforces Round 999 (Div. 3)"
);
assert.strictEqual(
  M.cleanDisplayText("A &amp; B <b>Contest</b>\n\tRound"),
  "A & B Contest Round"
);
const neutralized = M.neutralizeMarkup('<script>alert(1)</script><img src="https://evil.invalid/x"> Round &amp; Fun');
assert.ok(!neutralized.includes("<"), "neutralizeMarkup must remove '<'");
assert.ok(!neutralized.includes(">"), "neutralizeMarkup must remove '>'");
assert.ok(!neutralized.includes("<img"), "neutralizeMarkup must block img tags");
assert.ok(!neutralized.includes("<script"), "neutralizeMarkup must block script tags");
assert.ok(neutralized.includes("Round and Fun"));

const doubleEncoded = M.neutralizeMarkup("&lt;img src=x onerror=alert(1)&gt; Test");
assert.ok(!doubleEncoded.includes("<"), "double-encoded markup must be neutralized");
assert.ok(!doubleEncoded.includes(">"), "double-encoded markup must be neutralized");
assert.ok(doubleEncoded.includes("Test"));

assert.ok(M.cleanDisplayText("x".repeat(300), 140).length <= 140, "display text must be length-capped");

// 2. URL allowlisting
assert.strictEqual(
  M.safeContestUrl("https://codeforces.com/contestRegistration/2304"),
  "https://codeforces.com/contestRegistration/2304"
);
assert.strictEqual(
  M.safeContestUrl("https://atcoder.jp/contests/abc489"),
  "https://atcoder.jp/contests/abc489"
);
assert.strictEqual(
  M.safeContestUrl("https://www.codechef.com/START270"),
  "https://www.codechef.com/START270"
);
assert.strictEqual(
  M.safeContestUrl("https://leetcode.com/contest/weekly-contest-533"),
  "https://leetcode.com/contest/weekly-contest-533"
);
assert.strictEqual(
  M.safeContestUrl("https://cses.fi/contests"),
  "https://cses.fi/contests"
);
// Rejected URLs
assert.strictEqual(M.safeContestUrl("http://codeforces.com/contest/1"), "");
assert.strictEqual(M.safeContestUrl("javascript:alert(1)"), "");
assert.strictEqual(M.safeContestUrl("https://evil.example/codeforces.com"), "");
assert.strictEqual(M.safeContestUrl("https://codeforces.com@evil.example/x"), "");
assert.strictEqual(M.safeContestUrl("https://codeforces.com/a b"), "");

// 3. Codeforces parsing + category detection
const now = 1797661000;
const cfSample = JSON.stringify({
  status: "OK",
  result: [
    {
      id: 2304,
      name: "Codeforces Round 1142 (Div. 3)",
      phase: "BEFORE",
      durationSeconds: 7200,
      startTimeSeconds: now + 3600
    },
    {
      id: 2302,
      name: "Codeforces Round 1142 (Div. 1 + Div. 2)",
      phase: "CODING",
      durationSeconds: 10800,
      startTimeSeconds: now - 600
    },
    {
      id: 999,
      name: "Finished Round",
      phase: "FINISHED",
      durationSeconds: 7200,
      startTimeSeconds: now - 90000
    },
    {
      id: 2305,
      name: "Educational Codeforces Round 200 (Rated for Div. 2)",
      phase: "BEFORE",
      durationSeconds: 7200,
      startTimeSeconds: 999 // invalid timestamp
    },
    {
      id: 2306,
      name: '<img src="https://evil.invalid/t">Injected Round (Div. 4)',
      phase: "BEFORE",
      durationSeconds: 7200,
      startTimeSeconds: now + 7200
    }
  ]
});
const cf = M.parseCodeforces(cfSample, now);
assert.strictEqual(cf.length, 3);
assert.strictEqual(cf[0].category, "Div. 3");
assert.strictEqual(cf[0].url, "https://codeforces.com/contestRegistration/2304");
assert.strictEqual(cf[1].category, "Div. 1+2");
assert.strictEqual(cf[1].isLive, true);
assert.strictEqual(cf[1].url, "https://codeforces.com/contest/2302");
assert.strictEqual(cf[2].category, "Div. 4");
assert.ok(!cf[2].name.includes("<img"));

// 4. AtCoder HTML parsing + category detection
const acHtml = `
<div id="contest-table-upcoming"><table><tbody>
  <tr>
    <td><time class='fixtime'>2026-12-20 21:00:00+0900</time></td>
    <td><a href="/contests/abc489">UNIQUE VISION Programming Contest 2026 (ChristmasAtCoder Beginner Contest 489)</a></td>
    <td class="text-center">01:40</td>
    <td class="text-center"> - 1999</td>
  </tr>
  <tr>
    <td><time class='fixtime'>2026-12-26 15:00:00+0900</time></td>
    <td><a href="/contests/ahc076">AtCoder Heuristic Contest 076</a></td>
    <td class="text-center">04:00</td>
    <td class="text-center">All</td>
  </tr>
  <tr>
    <td><time class='fixtime'>2026-12-27 21:00:00+0900</time></td>
    <td><a href="/contests/agc081">AtCoder Grand Contest 081</a></td>
    <td class="text-center">03:00</td>
    <td class="text-center">2400 - </td>
  </tr>
</tbody></table></div>`;
const ac = M.parseAtCoder(acHtml, now);
assert.strictEqual(ac.length, 3);
assert.strictEqual(ac[0].id, "AC:abc489");
assert.strictEqual(ac[0].category, "Beginner · -1999");
assert.strictEqual(ac[0].durationSec, 6000);
assert.strictEqual(ac[0].url, "https://atcoder.jp/contests/abc489");
assert.ok(ac[0].name.includes("Christmas AtCoder"));
// 2026-12-20 21:00:00+0900 == 2026-12-20 12:00:00Z == 2026-12-20 17:30:00 IST (5:30 PM IST)
assert.strictEqual(M.formatStartTime(ac[0].startSec, "IST"), "Sun, 20 Dec · 5:30 PM IST");
assert.strictEqual(M.formatStartTime(ac[0].startSec, "UTC"), "Sun, 20 Dec · 12:00 PM UTC");
assert.strictEqual(ac[1].category, "Heuristic");
assert.strictEqual(ac[2].category, "Grand · 2400-");

// 5. CodeChef parsing
const ccSample = JSON.stringify({
  present_contests: [],
  future_contests: [
    {
      contest_code: "START270",
      contest_name: "Starters 270",
      contest_start_date_iso: "2026-12-23T20:00:00+05:30",
      contest_duration: "120"
    },
    {
      contest_code: "DSAMONDAY034",
      contest_name: "Monday Munch - DSA Challenge 034 (Rated)",
      contest_start_date_iso: "2026-12-21T19:00:00+05:30",
      contest_duration: "180"
    }
  ]
});
const cc = M.parseCodeChef(ccSample, now);
assert.strictEqual(cc.length, 2);
assert.strictEqual(cc[0].category, "Starters");
assert.strictEqual(cc[0].url, "https://www.codechef.com/START270");
assert.strictEqual(cc[0].durationSec, 7200);
assert.strictEqual(M.formatStartTime(cc[0].startSec, "IST"), "Wed, 23 Dec · 8:00 PM IST");
assert.strictEqual(cc[1].category, "DSA");

// 6. LeetCode parsing
const lcSample = JSON.stringify({
  data: {
    upcomingContests: [
      { title: "Biweekly Contest 198", titleSlug: "biweekly-contest-198", startTime: now + 10000, duration: 5400 },
      { title: "Weekly Contest 533", titleSlug: "weekly-contest-533", startTime: now + 50000, duration: 5400 }
    ]
  }
});
const lc = M.parseLeetCode(lcSample, now);
assert.strictEqual(lc.length, 2);
assert.strictEqual(lc[0].category, "Biweekly");
assert.strictEqual(lc[0].url, "https://leetcode.com/contest/biweekly-contest-198");
assert.strictEqual(lc[1].category, "Weekly");

// 7. Merge, sort, cap
const merged = M.mergeContests({ CF: cf, AC: ac, CC: cc, LC: lc }, now, ["CF", "AC", "CC", "LC"]);
assert.strictEqual(merged[0].isLive, true);
assert.strictEqual(merged[0].id, "CF:2302");
assert.strictEqual(merged[1].id, "CF:2304");

// 8. Countdown & duration formatting
assert.strictEqual(M.formatDuration(6000), "1h 40m");
assert.strictEqual(M.formatDuration(7200), "2h");
assert.strictEqual(M.formatDuration(2700), "45m");
assert.strictEqual(M.formatDuration(1209600), "14d");
assert.strictEqual(M.formatCountdown(90061, false), "1d 1h");
assert.strictEqual(M.formatCountdown(7500, false), "2h 5m");
assert.strictEqual(M.formatCountdown(125, true), "2m 5s");
assert.strictEqual(M.formatCountdown(125, false), "2m");
assert.strictEqual(M.formatCountdown(42, true), "42s");

// 9. Due reminders (no double-firing, respects mute)
const remList = [
  { id: "CF:1", startSec: now + 2400, endSec: now + 9600, platform: "CF", name: "R1", category: "Div. 3", tags: ["Div. 3"], hostType: "official", url: "https://codeforces.com/contestRegistration/1" },
  { id: "CF:2", startSec: now + 600, endSec: now + 7800, platform: "CF", name: "R2", category: "Div. 2", tags: ["Div. 2"], hostType: "official", url: "https://codeforces.com/contestRegistration/2" },
  { id: "CF:3", startSec: now + 600, endSec: now + 7800, platform: "CF", name: "Muted", category: "Div. 1", tags: ["Div. 1"], hostType: "official", url: "https://codeforces.com/contestRegistration/3" },
  { id: "AC:1", startSec: now - 30, endSec: now + 5970, platform: "AC", name: "Live", category: "Beginner", tags: ["Beginner"], hostType: "external", url: "https://atcoder.jp/contests/abc1" },
  { id: "CF:4", startSec: now + 1800, endSec: now + 9000, platform: "CF", name: "Combined", category: "Div. 1+2", tags: ["Div. 1", "Div. 2"], hostType: "official", url: "https://codeforces.com/contestRegistration/4" }
];
const due = M.findDueReminders(remList, now, [60, 15], { "CF:2@15": now - 10 }, { "CF:3": true }, []);
assert.strictEqual(due.length, 3);
assert.strictEqual(due[0].key, "CF:1@60");
assert.strictEqual(due[1].key, "AC:1@0");
assert.strictEqual(due[2].key, "CF:4@60");

// 10. Official vs External segregation
assert.strictEqual(M.classifyHost("CF", "Codeforces Round 1142 (Div. 2)", "2303"), "official");
assert.strictEqual(M.classifyHost("CF", "Educational Codeforces Round 200 (Rated for Div. 2)", "2310"), "official");
assert.strictEqual(M.classifyHost("CF", "Hello 2027", "2306"), "official");
assert.strictEqual(M.classifyHost("CF", "2026-2027 ICPC, SWERC (Unrated, Online Mirror, ICPC Rules, Teams Preferred)", "2299"), "external");
assert.strictEqual(M.classifyHost("CF", "ICPC 2026 Online Challenge 2 powered by Huawei", "2291"), "external");
assert.strictEqual(M.classifyHost("CF", "Pinely Round 5 (Div. 1 + Div. 2)", "2350"), "external");

assert.strictEqual(M.classifyHost("AC", "AtCoder Beginner Contest 491", "abc491"), "official");
assert.strictEqual(M.classifyHost("AC", "AtCoder Goods Programming Contest (AtCoder Beginner Contest 490)", "abc490"), "official");
assert.strictEqual(M.classifyHost("AC", "AtCoder Grand Contest 081", "agc081"), "official");
assert.strictEqual(M.classifyHost("AC", "UNIQUE VISION Programming Contest 2026 (Christmas AtCoder Beginner Contest 489)", "abc489"), "external");
assert.strictEqual(M.classifyHost("AC", "ALGO ARTIS Programming Contest 2027 January（AtCoder Regular Contest-- 235）", "arc235"), "external");
assert.strictEqual(M.classifyHost("AC", "The 4th Masters Championship-qual-", "masters2027-qual"), "external");

assert.strictEqual(M.classifyHost("CC", "Starters 270", "START270"), "official");
assert.strictEqual(M.classifyHost("CC", "Monday Munch - DSA Challenge 034 (Rated)", "DSAMONDAY034"), "official");
assert.strictEqual(M.classifyHost("CC", "Campus Chapter Contest", "CCCH2026"), "external");

assert.strictEqual(M.classifyHost("LC", "Weekly Contest 533", "weekly-contest-533"), "official");
assert.strictEqual(M.classifyHost("LC", "Biweekly Contest 198", "biweekly-contest-198"), "official");

// 11. Tag extraction & tag-filtered reminders
const div12Tags = M.extractTags("CF", "Codeforces Round 1142 (Div. 1 + Div. 2)", "2302");
assert.ok(div12Tags.includes("Div. 1") && div12Tags.includes("Div. 2"));
const eduTags = M.extractTags("CF", "Educational Codeforces Round 200 (Rated for Div. 2)", "2310");
assert.ok(eduTags.includes("Educational") && eduTags.includes("Div. 2"));
const sponsoredAbcTags = M.extractTags("AC", "UNIQUE VISION Programming Contest 2026 (Christmas AtCoder Beginner Contest 489)", "abc489");
assert.deepStrictEqual(Array.from(sponsoredAbcTags), ["Beginner"]);

// Only Div. 2 -> matches CF:4 (Div. 1+2), skips CF:1 (Div. 3) and AC:1 (Beginner)
const dueDiv2 = M.findDueReminders(remList, now, [60, 15], { "CF:2@15": now - 10 }, { "CF:3": true }, ["Div. 2"]);
assert.strictEqual(dueDiv2.length, 1);
assert.strictEqual(dueDiv2[0].key, "CF:4@60");

// Only Beginner -> matches AC:1 (even though external)
const dueBeg = M.findDueReminders(remList, now, [60, 15], {}, {}, ["Beginner"]);
assert.strictEqual(dueBeg.length, 1);
assert.strictEqual(dueBeg[0].key, "AC:1@0");

// Reject unknown/markup tags
const normTags = M.normalizeReminderTags(["Div. 2", "<script>alert(1)</script>", "Beginner", "Div. 2", "Bogus"]);
assert.deepStrictEqual(Array.from(normTags), ["Div. 2", "Beginner"]);

// 12. Registered contests: sync + 30m/5m reminders + no double-notify
const regMap = {
  "CF:10": {
    id: "CF:10",
    platform: "CF",
    platformName: "Codeforces",
    name: "Old R10",
    category: "Div. 3",
    hostType: "official",
    tags: ["Div. 3"],
    startSec: now + 1500, // 25m from now -> triggers 30m reminder even though tag filter is ["Beginner"]
    durationSec: 7200,
    endSec: now + 8700,
    url: "https://codeforces.com/contestRegistration/10",
    registeredAt: now - 300
  },
  "AC:abc9": {
    id: "AC:abc9",
    platform: "AC",
    platformName: "AtCoder",
    name: "ABC 9",
    category: "Beginner",
    hostType: "official",
    tags: ["Beginner"],
    startSec: now + 240, // 4m from now -> triggers 5m reminder
    durationSec: 6000,
    endSec: now + 6240,
    url: "https://atcoder.jp/contests/abc9",
    registeredAt: now - 900
  },
  "CF:OLD": {
    id: "CF:OLD",
    platform: "CF",
    name: "Expired",
    category: "Div. 2",
    startSec: now - 35000,
    durationSec: 7200,
    endSec: now - 27800,
    url: "https://codeforces.com/contest/1"
  }
};
const syncedReg = M.syncRegistered(
  regMap,
  [{ id: "CF:10", platform: "CF", platformName: "Codeforces", name: "Fresh R10", category: "Div. 3", hostType: "official", tags: ["Div. 3"], startSec: now + 1500, durationSec: 7200, endSec: now + 8700, url: "https://codeforces.com/contestRegistration/10" }],
  now
);
assert.ok(syncedReg["CF:10"]);
assert.strictEqual(syncedReg["CF:10"].name, "Fresh R10");
assert.ok(!syncedReg["CF:OLD"], "contests ended >6h ago must be pruned");

const regDue = M.findDueRegisteredReminders(syncedReg, now, {});
assert.strictEqual(regDue.length, 2);
assert.ok(regDue.some((r) => r.key === "reg:CF:10@30" && r.leadMin === 30));
assert.ok(regDue.some((r) => r.key === "reg:AC:abc9@5" && r.leadMin === 5));

// Already-sent 30m does not re-fire
const regDueAfter = M.findDueRegisteredReminders(syncedReg, now, { "reg:CF:10@30": now - 5 });
assert.strictEqual(regDueAfter.length, 1);
assert.strictEqual(regDueAfter[0].key, "reg:AC:abc9@5");

// General reminders skip registered contests
const genSkipReg = M.findDueReminders(
  [{ id: "CF:10", startSec: now + 1500, endSec: now + 8700, platform: "CF", name: "Fresh R10", category: "Div. 3", tags: ["Div. 3"], url: "https://codeforces.com/contestRegistration/10" }],
  now, [60, 15], {}, {}, [], syncedReg
);
assert.strictEqual(genSkipReg.length, 0);

// 13. Regression: malformed AtCoder HTML with missing terminators completes quickly (linear time)
const t0 = Date.now();
const badAc1 = '<div id="contest-table-upcoming"><tbody>' + "<tr><td><a>".repeat(20000);
assert.strictEqual(M.parseAtCoder(badAc1, now).length, 0);
const badAc2 = '<div id="contest-table-upcoming"><tbody><tr>' + "<td>x".repeat(40000) + "</tr></tbody>";
assert.strictEqual(M.parseAtCoder(badAc2, now).length, 0);
const badAc3 = "x".repeat(600000); // > 512 KB cap
assert.strictEqual(M.parseAtCoder(badAc3, now).length, 0);
const elapsedMs = Date.now() - t0;
assert.ok(elapsedMs < 200, `parseAtCoder malformed input took too long: ${elapsedMs}ms`);

// 14. Regression: state-file cap constant exists and is sensible
assert.strictEqual(M.MAX_STATE_BYTES, 65536);

// 15. Regression: numeric HTML entity markup is stripped & neutralized
const numEnt = M.neutralizeMarkup("&#60;img src=x onerror=alert(1)&#62;&#x3C;script&#x3E;Round 7");
assert.ok(!numEnt.includes("<") && !numEnt.includes(">"));
assert.ok(!numEnt.includes("img") && !numEnt.includes("script"));
assert.ok(numEnt.includes("Round 7"));

// 16. Regression: huge JSON arrays of empty objects exit quickly due to iteration caps
const t1 = Date.now();
const bigEmpty = JSON.stringify({ status: "OK", result: new Array(100000).fill({}) });
assert.strictEqual(M.parseCodeforces(bigEmpty, now).length, 0);
assert.ok(Date.now() - t1 < 200, "parseCodeforces iteration cap too slow");

console.log("ALL MODEL TESTS PASSED");
