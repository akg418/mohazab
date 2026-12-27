import { Mohazab } from './index.js';

// Values under these keys are never read or changed unless listed in `fields`.
const SENSITIVE = /pass(word|wd|phrase|code)?$|^pwd$|secret|token|otp$|^pin$|api_?-?key|credential|signature|authorization/i;

/** Express / Connect middleware for parsed JSON bodies. mode: 'reject' (422) or 'censor'. */
export function mohazab({ mode = 'reject', fields, filter, ...options } = {}) {
  const f = filter ?? new Mohazab(options);
  const wanted = (key) => !fields || fields.includes(key);
  return (req, res, next) => {
    const bad = new Set();
    const visit = (value, key, active) => {
      if (typeof value === 'string') {
        if (!active || !f.check(value)) return value;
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
    if (bad.size && mode === 'reject') {
      res.statusCode = 422;
      res.setHeader('Content-Type', 'application/json');
      return res.end(JSON.stringify({ error: 'profanity', fields: [...bad] }));
    }
    next();
  };
}
export default mohazab;
