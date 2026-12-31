/**
 * Writes a plain PDF of words, with the letters every PDF reader has. It needs
 * no other package. People's names have to be in those letters: see [fits].
 */

// How wide Helvetica's letters are, from space to "~", in thousandths.
const widths = [
  278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556, 556, 556, 278, 278, 584, 584, 584, 556,
  1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556,
  333, 556, 556, 500, 556, 556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584,
];
// Letters that sit elsewhere in this set than in Unicode.
const moved: Record<string, number> = { '\u20ac': 0x80, '\u2026': 0x85, '\u0160': 0x8a, '\u0152': 0x8c, '\u017d': 0x8e, '\u2018': 0x91, '\u2019': 0x92, '\u201c': 0x93, '\u201d': 0x94, '\u2022': 0x95, '\u2013': 0x96, '\u2014': 0x97, '\u0161': 0x9a, '\u0153': 0x9c, '\u017e': 0x9e, '\u0178': 0x9f };
const codeOf = (letter: string) => {
  const code = letter.codePointAt(0)!;
  return moved[letter] ?? ((code >= 32 && code < 127) || (code >= 160 && code < 256) ? code : null);
};

/** Whether a name can be written as it is. */
export const fits = (words: string) => [...words.normalize('NFC')].every((letter) => codeOf(letter) !== null);

/** The nearest letters, for a title. A name is never changed: it is asked for again. */
const plainer: Record<string, string> = { '\u0141': 'L', '\u0142': 'l', '\u0110': 'D', '\u0111': 'd', '\u0131': 'i' };
const near = (words: string) => [...words.normalize('NFC')].map((letter) =>
  codeOf(letter) !== null ? letter : plainer[letter] ?? [...letter.normalize('NFKD')].filter((one) => codeOf(one) !== null).join('')).join('').replace(/ {2,}/g, ' ');

const wide = (words: string, size: number) =>
  [...words].reduce((sum, letter) => sum + (widths[letter.codePointAt(0)! - 32] ?? 600), 0) * size / 1000;
const written = (words: string) => [...words].map((letter) => {
  const code = codeOf(letter)!;
  return code === 40 || code === 41 || code === 92 ? `\\${letter}` : code < 127 ? letter : `\\${code.toString(8).padStart(3, '0')}`;
}).join('');

export interface Line { text: string; size?: number; bold?: boolean; gap?: number }

const page = { width: 595, height: 842, side: 64, top: 72, bottom: 72 };

export function writePdf(title: string, lines: Line[]): Buffer {
  const pages: string[][] = [[]];
  let y = page.height - page.top;
  const room = page.width - page.side * 2;
  for (const { text, size = 11, bold = false, gap = 6 } of lines) {
    const rows: string[] = [];
    let row = '';
    for (const word of near(text).split(' ')) {
      const longer = row ? `${row} ${word}` : word;
      // Bold is a little wider.
      if (row && wide(longer, size) * (bold ? 1.07 : 1) > room) { rows.push(row); row = word; } else row = longer;
    }
    rows.push(row);
    for (const one of rows) {
      if (y < page.bottom) { pages.push([]); y = page.height - page.top; }
      pages.at(-1)!.push(`BT /${bold ? 'B' : 'R'} ${size} Tf ${page.side} ${y.toFixed(1)} Td (${written(one)}) Tj ET`);
      y -= size * 1.45;
    }
    y -= gap;
  }
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R /Lang (en-GB) >>',
    `<< /Type /Pages /Count ${pages.length} /Kids [${pages.map((_, i) => `${6 + i * 2} 0 R`).join(' ')}] >>`,
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>',
    `<< /Title (${written(near(title))}) /Producer (MarzNet) >>`,
    ...pages.flatMap((rows, i) => {
      const content = rows.join('\n');
      return [
        `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${page.width} ${page.height}] /Resources << /Font << /R 3 0 R /B 4 0 R >> >> /Contents ${7 + i * 2} 0 R >>`,
        `<< /Length ${Buffer.byteLength(content, 'latin1')} >>\nstream\n${content}\nendstream`,
      ];
    }),
  ];
  let file = '%PDF-1.4\n%\xe2\xe3\xcf\xd3\n';
  const places = objects.map((object, i) => {
    const at = file.length;
    file += `${i + 1} 0 obj\n${object}\nendobj\n`;
    return at;
  });
  const table = file.length;
  file += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${places.map((at) => `${String(at).padStart(10, '0')} 00000 n \n`).join('')}`;
  file += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info 5 0 R >>\nstartxref\n${table}\n%%EOF\n`;
  return Buffer.from(file, 'latin1');
}
