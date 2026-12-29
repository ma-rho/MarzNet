/** A made-up tune as 16-bit sound at 22,050 a second. The same seed gives the same tune. */
export const songRate = 22_050;
export function song(seed, seconds) {
  let state = seed;
  const random = () => (state = (state * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
  const mix = new Float64Array(seconds * songRate);
  const beat = 0.22 + random() * 0.1;
  for (let at = 0; at < seconds; at += beat) {
    for (let voice = 0; voice < 3; voice++) {
      if (random() > 0.8) continue;
      const length = beat * (1 + random() * 3), pitch = 110 * 2 ** (Math.floor(random() * 36) / 12), loud = 0.1 + 0.15 * random();
      const from = Math.floor(at * songRate);
      for (let i = 0; i < length * songRate && from + i < mix.length; i++) {
        const time = i / songRate, fade = Math.exp((-3 * time) / length);
        for (let part = 1; part < 6; part++) mix[from + i] += (loud / part) * fade * Math.sin(2 * Math.PI * pitch * part * time);
      }
    }
  }
  const sound = Buffer.alloc(mix.length * 2);
  mix.forEach((value, i) => sound.writeInt16LE(Math.round(Math.max(-1, Math.min(1, value * 0.37)) * 32_000), i * 2));
  return sound;
}
