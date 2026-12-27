import { Mohazab } from './index.js';

// Values under these keys are never read or changed unless listed in `fields`.
const SENSITIVE = /pass(word|wd|phrase|code)?$|^pwd$|(secret|token)s?([_-]?(key|id|value|hash))?$|otp$|^pin$|(api|secret|private|access)[_-]?key|credentials?$|authorization$/i;
// A `signature` is either opaque data (kept as is) or a forum signature (checked).
const OPAQUE = /^[\w+/=.:;,%-]{16,}$/;

/** Express / Connect middleware for parsed JSON bodies. mode: 'reject' (422) or 'censor'.
 *  A body with more than `maxLength` characters to check gets 413: matching costs CPU time. */
export function mohazab({ mode = 'reject', fields, filter, maxLength = 20000, ...options } = {}) {
  const f = filter ?? new Mohazab(options);
  const wanted = (key) => !fields || fields.includes(key);
  return (req, res, next) => {
    const bad = new Set();
    let left = maxLength;
    const visit = (value, key, active) => {
      if (typeof value === 'string') {
        if (!active || (/signature$/i.test(key) && OPAQUE.test(value))) return value;
        if ((left -= value.length) < 0 || !f.check(value)) return value;
        bad.add(key);
        return mode === 'censor' ? f.censor(value) : value;
      }
      if (value && typeof value === 'object') {
        for (const k of Object.keys(value)) {
          const name = Array.isArray(value) ? key : k;
          if (!fields?.includes(name) && SENSITIVE.test(name)) continue;
          const clean = visit(value[k], name, active || wanted(name));
          if (clean !== value[k]) value[k] = clean;
        }
      }
      return value;
    };
    if (req.body !== undefined) req.body = visit(req.body, 'body', !fields);
    const fail = (status, error) => {
      res.statusCode = status;
      res.setHeader('Content-Type', 'application/json');
      res.end(JSON.stringify(error));
    };
    if (left < 0) return fail(413, { error: 'too_long', maxLength });
    if (bad.size && mode === 'reject') return fail(422, { error: 'profanity', fields: [...bad] });
    next();
  };
}
export default mohazab;
