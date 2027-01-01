// How temperatures are shown, and what one tap on − or + makes of a saved one. Run with `npm test` in web/.
import assert from "node:assert/strict";
import { test } from "node:test";
import { degDiff, fToC, shownTemp, stepTemp, temp, tempNum } from "../src/degrees.ts";

test("°C keeps its half degrees and tenths, so a phase reads the same as the plan on the chart", () => {
  for (const [c, shown] of [[34.7, "34.7°"], [20.5, "20.5°"], [21.11, "21.1°"], [24.9, "24.9°"]]) assert.equal(temp(c, "C"), shown);
  assert.equal(tempNum(20.5, "C"), "20.5");
});

test("no decimal on a whole °C, and °F stays in whole degrees", () => {
  assert.equal(temp(21, "C"), "21°");
  assert.equal(temp(24.98, "C"), "25°");
  assert.equal(temp(21.11, "F"), "70°");
  assert.equal(temp(20.5, "F"), "69°");
  assert.equal(temp(null, "C"), "—");
});

test("a fixed number of digits is still there for who asks", () => {
  assert.equal(temp(21, "C", 1), "21.0°");
  assert.equal(temp(28.3, "C", 0), "28°");
  assert.equal(temp(21.11, "F", 1), "70.0°");
});

test("two settings are compared by what they say", () => {
  assert.equal(shownTemp(15.56, "C"), 15.6);
  assert.equal(shownTemp(15.56, "F"), 60);
});

test("a flash set in °F reads the same in Settings as on Tonight while it runs, and one tap gives a half degree", () => {
  const hot = fToC(55);
  assert.equal(temp(hot, "C"), "12.8°");                 // Settings said 13.0°
  assert.equal(stepTemp(hot, 1, "C"), 13);
  assert.equal(stepTemp(hot, -1, "C"), 12.5);
});

test("a difference: whole °F, °C with the tenth that is there", () => {
  assert.equal(degDiff(2, "C"), "2");
  assert.equal(degDiff(1.5, "C"), "1.5");
  assert.equal(degDiff(1.5, "F"), "3");
});

test("°C: every tap changes what is shown, and lands on a half degree", () => {
  const up = [21.11]; for (let i = 0; i < 4; i++) up.push(stepTemp(up.at(-1), 1, "C"));
  assert.deepEqual(up.slice(1), [21.5, 22, 22.5, 23]);
  const down = [21.11]; for (let i = 0; i < 3; i++) down.push(stepTemp(down.at(-1), -1, "C"));
  assert.deepEqual(down.slice(1), [21, 20.5, 20]);
  for (let c = 10; c < 45; c += 0.07) for (const d of [1, -1]) {
    const to = stepTemp(c, d, "C");
    assert.notEqual(temp(to, "C"), temp(c, "C"));
    assert.ok(Number.isInteger(to * 2) && Math.sign(to - c) === d && Math.abs(to - c) < 0.56, `${c} ${d} ${to}`);
  }
});

test("°F: every tap is one whole degree from the one shown", () => {
  for (let c = 10; c < 45; c += 0.07) for (const d of [1, -1]) {
    const shown = Number(tempNum(c, "F")), to = Math.round(stepTemp(c, d, "F") * 100) / 100;      // (kept to 0.01 °C)
    assert.equal(Number(tempNum(to, "F")), shown + d);
  }
  assert.ok(Math.abs(stepTemp(fToC(70), 1, "F") - fToC(71)) < 1e-9);
});
