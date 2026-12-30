/**
 * The times written under tonight's chart: every second full hour, and the wake time at the end. A label that would
 * sit on top of the wake time's is left out (wake at 6:45 after the 6:00 mark used to print "6am6:45am").
 * `x` gives a time's place in pixels; `room` is the width one label needs, with a little air.
 */
export function horizonTicks(hours: number[], wake: number, x: (t: number) => number, room: number): number[] {
  const ticks = hours.filter((_, i) => i % 2 === 0 && Math.abs(wake - hours[i]) >= 60 && Math.abs(x(wake) - x(hours[i])) >= room);
  ticks.push(wake);
  return ticks.sort((a, b) => a - b);
}
