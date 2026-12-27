import type { Match, Mohazab } from './index.js';
export function useMohazab(text: string, filter?: Mohazab): { isProfane: boolean; matches: Match[]; censored: string };
