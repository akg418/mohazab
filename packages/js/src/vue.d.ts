import type { ComputedRef, Ref } from 'vue';
import type { Match, Mohazab } from './index.js';
export function useMohazab(text: Ref<string> | string, filter?: Mohazab): {
  isProfane: ComputedRef<boolean>; matches: ComputedRef<Match[]>; censored: ComputedRef<string>;
};
