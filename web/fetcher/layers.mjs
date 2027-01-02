// The seven model layers and their times, as Species.swift and ModelStep.swift have them. Change them there first.
// The variables of a layer are not here: the core knows them.

export const STEP = 10_800_000;   // three hours, in milliseconds
export const COUNT = 240;         // fields in 30 days

// core: its number in SaltCore.h. offset: milliseconds after 00:00 UTC of the first field each day.
// level: the share of the globe is counted above this. folder: what the app calls the layer's folder.
const AVERAGE = STEP / 2, AEROSOL = "tavg3_2d_aer_Nx";
export const LAYERS = {
  "salt": { core: 0, collection: AEROSOL, offset: AVERAGE, level: 0.1, folder: "fields" },
  "dust": { core: 1, collection: AEROSOL, offset: AVERAGE, level: 0.1, folder: "dust" },
  "vapor": { core: 2, collection: "inst3_2d_asm_Nx", offset: 0, level: 40, folder: "vapor" },
  "carbon": { core: 3, collection: AEROSOL, offset: AVERAGE, level: 0.1, folder: "carbon" },
  "sulfate-nitrate": { core: 4, collection: AEROSOL, offset: AVERAGE, level: 0.1, folder: "sulfate-nitrate" },
  "all-aerosols": { core: 5, collection: AEROSOL, offset: AVERAGE, level: 0.1, folder: "all-aerosols" },
  "rain": { core: 6, collection: "tavg3_2d_smp_Nx", offset: AVERAGE, level: 1, folder: "rain" },
};

/** 20261215_1330 for a time in milliseconds. */
export const nameOf = (time) => new Date(time).toISOString().replace(/^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d).*/, "$1$2$3_$4$5");

/** The time of a name such as 20261215_1330, or NaN if it is no time that the layer has. */
export function timeOf(name, { offset }) {
  const m = /^(\d{4})(\d\d)(\d\d)_(\d\d)(\d\d)$/.exec(name), time = m ? Date.UTC(+m[1], m[2] - 1, +m[3], +m[4], +m[5]) : NaN;
  return (time - offset) % STEP === 0 && nameOf(time) === name ? time : NaN;
}

/** The first of the 30 days that end with this field. */
export const oldestFor = (newest) => newest - (COUNT - 1) * STEP;
