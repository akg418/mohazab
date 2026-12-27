import type { Mohazab, Options } from './index.js';
export interface MiddlewareOptions extends Options {
  mode?: 'reject' | 'censor';
  /** Only check these body keys. Default: every string. */
  fields?: string[];
  filter?: Mohazab;
}
export function mohazab(options?: MiddlewareOptions): (req: any, res: any, next: (err?: unknown) => void) => void;
export default mohazab;
