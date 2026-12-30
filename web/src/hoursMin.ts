/** A length of time in minutes as whole hours and minutes. It is rounded to the minute before it is split, so an
 *  average of 479.7 minutes is 8 h 0 min; rounding the minutes on their own made it "7 h 60". */
export function hoursMin(min: number): [number, number] {
  const m = Math.max(0, Math.round(min));
  return [Math.floor(m / 60), m % 60];
}
