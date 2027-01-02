// The rounding of Species.swift and PanelsLayer.swift. What each number says is in panels/figures.js.

/** As C's %.Nf, which gives a tie to the even digit: 54.25 is 54.2. toFixed would say 54.3. */
export function fixed(value, digits) {
  const scaled = Math.fround(value) * 10 ** digits, whole = Math.floor(scaled);   // exact: a float has few enough bits
  const rounded = scaled - whole === 0.5 ? whole + (whole % 2) : Math.round(scaled);
  return (rounded / 10 ** digits).toFixed(digits);
}
