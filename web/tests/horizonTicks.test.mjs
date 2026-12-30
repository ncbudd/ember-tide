// The time labels under tonight's chart. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { horizonTicks } from "../src/components/horizonTicks.ts";

const H = 3600;
// a night from 21:00 to 07:30 drawn 330 px wide, as on a phone: 10.5 hours, about 31 px an hour
const from = 21 * H, to = 31.5 * H, width = 330;
const x = t => ((t - from) / (to - from)) * width;
const hours = Array.from({ length: 10 }, (_, i) => (22 + i) * H);          // 22:00 … 07:00
const at = h => h * H;
const clock = ts => ts.map(t => { const h = (t / H) % 24; return `${Math.floor(h)}:${String(Math.round((h % 1) * 60)).padStart(2, "0")}`; });
const room = 10 * 4.8;                                                       // a 10 px font

test("every second hour, then the wake time", () => {
  assert.deepEqual(clock(horizonTicks(hours, at(30.5), x, room)), ["22:00", "0:00", "2:00", "4:00", "6:30"]);
});

test("the hour mark just before the wake time is left out, not printed into it", () => {
  // the reported case: wake at 6:45 after the 6:00 mark
  assert.deepEqual(clock(horizonTicks(hours, at(30.75), x, room)), ["22:00", "0:00", "2:00", "4:00", "6:45"]);
  assert.deepEqual(clock(horizonTicks(hours, at(31.25), x, room)), ["22:00", "0:00", "2:00", "4:00", "7:15"]);
  assert.deepEqual(clock(horizonTicks(hours, at(31), x, room)), ["22:00", "0:00", "2:00", "4:00", "7:00"]);
});

test("a mark far enough from the wake time stays", () => {
  const wide = t => x(t) * 3;                                                // a tablet: three times the room
  assert.deepEqual(clock(horizonTicks(hours, at(31.25), wide, room)), ["22:00", "0:00", "2:00", "4:00", "6:00", "7:15"]);
  assert.deepEqual(clock(horizonTicks(hours, at(32), x, room)).slice(-2), ["6:00", "8:00"]);
});

test("wake on an hour mark is printed once", () => {
  assert.deepEqual(clock(horizonTicks(hours, at(30), x, room)), ["22:00", "0:00", "2:00", "4:00", "6:00"]);
});

test("no two labels are ever closer than the room one needs", () => {
  for (let wake = 28 * H; wake <= 33 * H; wake += 300) {
    for (const scale of [0.8, 1, 1.5, 3]) {
      const px = t => x(t) * scale, ticks = horizonTicks(hours, wake, px, room);
      assert.equal(ticks[ticks.length - 1] === wake || ticks.includes(wake), true);
      const w = px(wake);
      for (const t of ticks) if (t !== wake) assert.ok(Math.abs(px(t) - w) >= room, `${clock([t])} and ${clock([wake])} at ${scale}`);
    }
  }
});

test("no hours at all still shows the wake time", () => {
  assert.deepEqual(horizonTicks([], at(30), x, room), [at(30)]);
});
