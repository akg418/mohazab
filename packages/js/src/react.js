import { useMemo } from 'react';
import { Mohazab } from './index.js';

let shared;
/** Works in React and React Native. Pass a `filter` created outside the component to customise. */
export function useMohazab(text, filter) {
  return useMemo(() => {
    const f = filter ?? (shared ??= new Mohazab());
    const matches = f.find(text);
    return { isProfane: matches.length > 0, matches, censored: f.censor(text) };
  }, [text, filter]);
}
