// Hears the notes in the music as they start, so the speakers can answer in time with it.
//
// Each time it's asked, it compares how loud every pitch is now with how loud it was a
// moment ago. A note starting shows up as a lot of pitches getting louder at once. When
// that rise stands well clear of what's been usual over the last second or so, it's a beat.

/** How long after one beat before another can be heard, in milliseconds. */
const GAP = 170;
/** How far back "usual" looks, in milliseconds. */
const MEMORY = 1200;

/**
 * Listens through `analyser`, a Web Audio AnalyserNode the music runs into. Returns a
 * function to call once a frame with the time in milliseconds. It answers 0 when nothing
 * has just started, or how strongly a note began, from just above 0 to 1.
 */
export function createListener(analyser) {
  analyser.fftSize = 1024;
  analyser.smoothingTimeConstant = 0;
  const count = analyser.frequencyBinCount;
  const perBin = analyser.context.sampleRate / analyser.fftSize;
  // The range a piano mostly lives in. Above it is hiss; below it, rumble.
  const low = Math.max(1, Math.floor(60 / perBin));
  const high = Math.min(count, Math.ceil(5000 / perBin));
  // Quiet enough to ignore: a rise smaller than this, summed over the range, is nothing.
  const floor = (high - low) * 0.02;

  const decibels = new Float32Array(count);
  const before = new Float32Array(count);
  /** Recent rises, as [time, rise], oldest first. */
  const recent = [];
  let last = 0;

  return function hear(time) {
    analyser.getFloatFrequencyData(decibels);
    let rise = 0;
    for (let bin = low; bin < high; bin += 1) {
      // Loudness as the ear takes it, more or less: big differences count for less.
      const level = Number.isFinite(decibels[bin]) ? Math.log1p(1000 * 10 ** (decibels[bin] / 20)) : 0;
      if (level > before[bin]) rise += level - before[bin];
      before[bin] = level;
    }

    while (recent.length && time - recent[0][0] > MEMORY) recent.shift();
    let usual = 0;
    for (const [, past] of recent) usual += past;
    usual = recent.length ? usual / recent.length : rise;
    recent.push([time, rise]);

    const bar = Math.max(floor, usual * 1.7);
    if (rise <= bar || time - last < GAP) return 0;
    last = time;
    return Math.min(1, 0.25 + (rise / bar - 1) * 0.15);
  };
}
