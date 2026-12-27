import { computed, unref } from 'vue';
import { Mohazab } from './index.js';

let shared;
/** Vue 3 composable. `text` may be a ref. */
export function useMohazab(text, filter) {
  const f = filter ?? (shared ??= new Mohazab());
  const matches = computed(() => f.find(unref(text)));
  return {
    matches,
    isProfane: computed(() => matches.value.length > 0),
    censored: computed(() => f.censor(unref(text))),
  };
}
