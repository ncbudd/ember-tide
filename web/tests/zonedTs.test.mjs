// A time typed in the home's time zone, as an instant.
// Found in the review before 1.0: on a night the clocks change, "Fix this night" saved times an hour off, because
// the zone's offset was read at the wrong instant (the typed time taken as UTC) instead of at the time itself.
import test from "node:test";
import assert from "node:assert/strict";
import { zonedTs } from "../src/zonedTs.ts";

const utc = (s) => Date.parse(s + ":00Z") / 1000;
const NY = "America/New_York", BERLIN = "Europe/Berlin", SYDNEY = "Australia/Sydney";

test("ordinary days", () => {
  assert.equal(zonedTs(2026, 12, 15, 7, 0, NY), utc("2026-12-15T12:00"));
  assert.equal(zonedTs(2026, 7, 15, 7, 0, NY), utc("2026-07-15T11:00"));
  assert.equal(zonedTs(2026, 12, 15, 23, 30, BERLIN), utc("2026-12-15T22:30"));
  assert.equal(zonedTs(2026, 12, 15, 6, 15, "Asia/Kolkata"), utc("2026-12-15T00:45"));
  assert.equal(zonedTs(2026, 12, 15, 6, 15, "UTC"), utc("2026-12-15T06:15"));
});

test("New York, the night the clocks go back (1 November 2026, 2:00 becomes 1:00)", () => {
  assert.equal(zonedTs(2026, 10, 31, 23, 0, NY), utc("2026-11-01T03:00"));
  assert.equal(zonedTs(2026, 11, 1, 0, 30, NY), utc("2026-11-01T04:30"));
  assert.equal(zonedTs(2026, 11, 1, 3, 0, NY), utc("2026-11-01T08:00"));       // was saved as 2:00
  assert.equal(zonedTs(2026, 11, 1, 4, 45, NY), utc("2026-11-01T09:45"));      // was saved as 3:45
  assert.equal(zonedTs(2026, 11, 1, 7, 0, NY), utc("2026-11-01T12:00"));
});

test("New York, the night the clocks go forward (14 March 2027, 2:00 becomes 3:00)", () => {
  assert.equal(zonedTs(2027, 3, 14, 1, 30, NY), utc("2027-03-14T06:30"));
  assert.equal(zonedTs(2027, 3, 14, 3, 30, NY), utc("2027-03-14T07:30"));      // was saved as 4:30
  assert.equal(zonedTs(2027, 3, 14, 6, 0, NY), utc("2027-03-14T10:00"));       // was saved as 7:00
  assert.equal(zonedTs(2027, 3, 14, 7, 30, NY), utc("2027-03-14T11:30"));
});

test("Berlin, both changes", () => {
  assert.equal(zonedTs(2026, 10, 25, 1, 30, BERLIN), utc("2026-10-24T23:30"));  // was saved as 2:30
  assert.equal(zonedTs(2026, 10, 25, 3, 30, BERLIN), utc("2026-10-25T02:30"));
  assert.equal(zonedTs(2027, 3, 28, 1, 30, BERLIN), utc("2027-03-28T00:30"));   // was saved as 0:30
  assert.equal(zonedTs(2027, 3, 28, 3, 30, BERLIN), utc("2027-03-28T01:30"));
});

test("Sydney: the evening before the clocks go back is not an hour off either", () => {
  assert.equal(zonedTs(2027, 4, 3, 22, 30, SYDNEY), utc("2027-04-03T11:30"));   // was saved as 11:30 PM
  assert.equal(zonedTs(2027, 4, 4, 7, 0, SYDNEY), utc("2027-04-03T21:00"));
});

test("an hour the clocks skip counts as the time after the change", () => {
  assert.equal(zonedTs(2027, 3, 14, 2, 30, NY), utc("2027-03-14T07:30"));       // 3:30 AM daylight time
  assert.equal(zonedTs(2027, 3, 28, 2, 30, BERLIN), utc("2027-03-28T01:30"));
});

const wall = (ts, tz) => {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
    .formatToParts(new Date(ts * 1000)).map(x => [x.type, x.value]));
  return [+p.year, +p.month, +p.day, +p.hour, +p.minute];
};

test("every half hour of a year reads back as the time that was typed, in seven zones", () => {
  for (const tz of [NY, BERLIN, SYDNEY, "Asia/Kolkata", "America/St_Johns", "Pacific/Auckland", "America/Phoenix"]) {
    let twice = 0;
    for (let t = utc("2026-06-01T00:00"); t < utc("2027-06-01T00:00"); t += 1800) {
      const w = wall(t, tz);
      const got = zonedTs(...w, tz);
      assert.deepEqual(wall(got, tz), w, `${tz} ${w.join("-")}`);
      if (got !== t) {                       // only a time the clocks show twice may come out as its other reading
        assert.equal(Math.abs(got - t), 3600, `${tz} ${w.join("-")}`);
        twice++;
      }
    }
    assert.ok(twice <= 2, `${tz}: ${twice} half hours came out as another instant`);
  }
});
