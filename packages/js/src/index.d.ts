/** What kind of offence. `custom` = a word you added. */
export type Category = 'hate' | 'religion' | 'threat' | 'sexual' | 'vulgar' | 'insult' | 'custom';
export interface Match {
  word: string;
  match: string;
  language: string;
  severity: 1 | 2 | 3;
  category: Category;
  /** A second-person word (you, يا, tú) is next to it. False for languages without such a list. */
  directed: boolean;
  start: number;
  end: number;
}
export interface Options {
  /** Language codes. Default: all. */
  languages?: string[];
  /** Extra words: `word`, `word*` (prefix), `*word*` (anywhere). */
  words?: string[];
  /** Never flagged. Same notation. */
  allow?: string[];
  /** 1 mild, 2 strong, 3 severe. Default 1. */
  minSeverity?: 1 | 2 | 3;
  /** One character repeats per letter; longer strings replace the match. */
  mask?: string;
  /** full `****`, first `d***`, edges `d**n`, vowels `d*mn`, grawlix `@#$%`. Default full. */
  maskStyle?: 'full' | 'first' | 'edges' | 'vowels' | 'grawlix';
  /** Accept words written with the exact vocalisation they have in the Quran. Default false. */
  quran?: boolean;
  /** Only flag these kinds. Your own words are always flagged. Default: all. */
  categories?: Exclude<Category, 'custom'>[];
  /** Read through tags and character references: `id<b>i</b>ot`, `idi&#111;t`. Default false. */
  html?: boolean;
}
export type Mask = string | ((match: Match) => string);
export class Mohazab {
  constructor(options?: Options);
  add(...words: string[]): this;
  allow(...words: string[]): this;
  check(text: string | null | undefined): boolean;
  find(text: string | null | undefined): Match[];
  censor(text: string | null | undefined, mask?: Mask): string;
}
export const categories: Exclude<Category, 'custom'>[];
export const languages: { code: string; name: string }[];
export function check(text: string | null | undefined): boolean;
export function find(text: string | null | undefined): Match[];
export function censor(text: string | null | undefined, mask?: Mask): string;
export default Mohazab;
